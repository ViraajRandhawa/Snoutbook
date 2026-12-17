-- The Android waitlist confirmation email: one for each address that joins, queued by the
-- database and sent by the AI service on berry through Resend, the same way as the welcome
-- email (20261210000300; ai-service/app/admin/supa/welcome.py, kind WAITLIST).
--
-- A row is queued when join_android_waitlist (20261217100000) inserts an address; 'already',
-- 'invalid', 'busy' and the honeypot insert nothing, so they queue nothing. Removing the
-- address (leave, the six-month purge, or emptying the list by hand) deletes its row here
-- too, so nothing is sent to an address that has left. Resend's idempotency key is a hash of
-- the address, so a retry, or a rejoin within 24 hours, does not send twice.
create table public.waitlist_emails (
  waitlist_id bigint primary key references public.android_waitlist (id) on delete cascade,
  queued_at   timestamptz not null default now(),
  next_try_at timestamptz not null default now(),
  attempts    int not null default 0,
  sent_at     timestamptz,
  last_error  text
);
alter table public.waitlist_emails enable row level security;
revoke all on public.waitlist_emails from public, anon, authenticated;
create index waitlist_emails_due on public.waitlist_emails (next_try_at) where sent_at is null;
create index waitlist_emails_sent on public.waitlist_emails (sent_at) where sent_at is not null;

create function public.tg_queue_waitlist_email() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  insert into waitlist_emails (waitlist_id) values (new.id) on conflict do nothing;
  return null;
exception when others then  -- an email must never stop someone joining
  raise warning 'waitlist email not queued: %', sqlerrm;
  return null;
end $$;
revoke all on function public.tg_queue_waitlist_email() from public, anon, authenticated;

create trigger waitlist_email_queue
  after insert on public.android_waitlist
  for each row execute function public.tg_queue_waitlist_email();

-- Everyone who joined before this went live gets the same email once.
insert into public.waitlist_emails (waitlist_id)
  select id from public.android_waitlist on conflict do nothing;

-- #203 review P1: ?src=watch on the page made the sign-up's ops_alerts event an open
-- 'watch:waitlist' alert (tg_ops_alerts_dedupe), which the berry notifier never sees. Such a
-- source is now stored as none ('direct'). The rest of the function is as in 20261217100000.
create or replace function public.join_android_waitlist(
  p_email text, p_adult boolean, p_consent boolean,
  p_source text default null, p_website text default null)
returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_email text := _waitlist_email(left(p_email, 400));
  v_source text := lower(left(btrim(p_source), 20));
begin
  if coalesce(p_website, '') <> '' then
    return 'joined';                       -- a bot filled the hidden field
  end if;
  if not _waitlist_try() then
    return 'busy';
  end if;
  if v_email is null or p_adult is not true or p_consent is not true then
    return 'invalid';
  end if;
  -- 'watch' would make the ops_alerts event an alert of the outside watch's (ops_watch.sql,
  -- tg_ops_alerts_dedupe) instead of a sign-up.
  if v_source !~ '^[a-z0-9_-]{1,20}$' or v_source = 'watch' then
    v_source := null;
  end if;

  perform pg_advisory_xact_lock(hashtext('android_waitlist'));
  if exists (select 1 from android_waitlist where email = v_email) then
    return 'already';
  end if;
  if (select count(*) from android_waitlist where created_at > now() - interval '1 day') >= 100 then
    return 'busy';
  end if;
  insert into android_waitlist (email, source, adult, email_consent)
  values (v_email, v_source, true, true);
  insert into ops_alerts (kind, detail)
  values ('waitlist', jsonb_build_object('source', coalesce(v_source, 'direct')));
  return 'joined';
end $$;
