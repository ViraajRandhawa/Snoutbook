-- An alert when the day's mails reach 60 of Resend's free 100, a second one at 80, and one
-- when sign-up and reset mails come at Supabase's limit of 30 an hour. A refused mail leaves
-- nothing in the database, so the alerts come a little before that point.

-- One row per mail as it goes out: when, to how many addresses, and whether Auth sent it.
-- Not whose, so it stays when the account goes: Resend has counted it.
create table public.mails_sent (
  at   timestamptz not null,
  n    int not null,
  auth boolean not null
);
create index mails_sent_at on public.mails_sent (at);
alter table public.mails_sent enable row level security;
revoke all on public.mails_sent from anon, authenticated;

-- Auth keeps only the time of each account's last mail, so "send it again" was never seen.
create function public.tg_auth_mail_sent() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  mails int := (new.confirmation_sent_at is not null and new.confirmation_sent_at is distinct from old.confirmation_sent_at)::int
             + (new.recovery_sent_at is not null and new.recovery_sent_at is distinct from old.recovery_sent_at)::int
             + (new.reauthentication_sent_at is not null
                and new.reauthentication_sent_at is distinct from old.reauthentication_sent_at)::int
             -- to the old address and to the new one
             + 2 * (new.email_change_sent_at is not null and new.email_change_sent_at is distinct from old.email_change_sent_at)::int;
begin
  if mails > 0 then insert into mails_sent (at, n, auth) values (now(), mails, true); end if;
  return null;
exception when others then  -- a count must never stop someone signing up
  raise warning 'auth mail not counted: %', sqlerrm;
  return null;
end $$;
create trigger auth_mail_sent
  after insert or update of confirmation_sent_at, recovery_sent_at, reauthentication_sent_at, email_change_sent_at
  on auth.users for each row execute function public.tg_auth_mail_sent();

-- Ours: the argument is the column that gets its time when the mail has gone.
create function public.tg_mail_sent() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  sent timestamptz := (to_jsonb(new) ->> tg_argv[0])::timestamptz;
begin
  if sent is not null and (tg_op = 'INSERT' or sent is distinct from (to_jsonb(old) ->> tg_argv[0])::timestamptz) then
    insert into mails_sent (at, n, auth) values (sent, 1, false);
  end if;
  return null;
exception when others then  -- the mail has gone: that must be kept, or it goes twice
  raise warning 'mail not counted: %', sqlerrm;
  return null;
end $$;
revoke all on function public.tg_auth_mail_sent(), public.tg_mail_sent() from public, anon, authenticated;

create trigger mail_sent after insert or update of sent_at on public.welcome_emails
  for each row execute function public.tg_mail_sent('sent_at');
create trigger mail_sent after insert or update of sent_at on public.waitlist_emails
  for each row execute function public.tg_mail_sent('sent_at');
create trigger mail_sent after insert or update of sent_at on public.waitlist_invites
  for each row execute function public.tg_mail_sent('sent_at');
create trigger mail_sent after insert or update of sent_at on public.deletion_emails
  for each row execute function public.tg_mail_sent('sent_at');
-- Upkeep's notices to us about reports and sign-ups: upkeep.py notes each one it sent.
create trigger mail_sent after insert or update of at on public.upkeep_state
  for each row when (new.key in ('reports_mail', 'signups_mail')) execute function public.tg_mail_sent('at');

create function public.ops_watch_mail() returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  hour int;
  day int;
begin
  delete from mails_sent where at < now() - interval '2 days';
  select coalesce(sum(n) filter (where auth and at > now() - interval '1 hour'), 0),
         coalesce(sum(n) filter (where at >= date_trunc('day', now(), 'UTC')), 0)
    into hour, day from mails_sent;

  if hour >= 28 then
    perform ops_raise('mail:hour', 'urgent',
                      format('Sign-up and reset mails: %s in the last hour; past 30 Supabase refuses them', hour),
                      jsonb_build_object('last_hour', hour));
  elsif hour < 20 then  -- not at 27: around the limit it would come and go every few minutes
    perform ops_clear('mail:hour', 'ops_watch_mail');
  end if;
  if day >= 60 then
    perform ops_raise('mail:day', 'high', format('Mails today: %s of 100', day), jsonb_build_object('today', day));
  else
    perform ops_clear('mail:day', 'ops_watch_mail');
  end if;
  if day >= 80 then
    perform ops_raise('mail:refused', 'urgent',
                      format('Mails today: %s of 100. Past 100, sign-up and reset mails are refused until 00:00 UTC', day),
                      jsonb_build_object('today', day));
  else
    perform ops_clear('mail:refused', 'ops_watch_mail');
  end if;
end $$;
revoke all on function public.ops_watch_mail() from public, anon, authenticated;

select cron.schedule('snoutbook-ops-watch-mail', '*/5 * * * *', 'select public.ops_watch_mail()');
