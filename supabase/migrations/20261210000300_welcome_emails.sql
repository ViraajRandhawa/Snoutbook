-- The welcome email: one per account, queued by the database and sent by the AI
-- service on berry through Resend (ai-service/app/admin/supa/welcome.py).
--
-- An account is queued the first time it has a confirmed address: at once for
-- Apple and Google, after the confirmation link for email and password. The
-- primary key makes it once per user. Accounts that existed before this
-- migration are not queued; `welcome backfill` does that, by hand.
create table public.welcome_emails (
  user_id     uuid primary key references auth.users (id) on delete cascade,
  queued_at   timestamptz not null default now(),
  next_try_at timestamptz not null default now(),
  attempts    int not null default 0,
  sent_at     timestamptz,
  last_error  text
);
alter table public.welcome_emails enable row level security;
revoke all on public.welcome_emails from anon, authenticated;
create index welcome_emails_due on public.welcome_emails (next_try_at) where sent_at is null;
create index welcome_emails_sent on public.welcome_emails (sent_at) where sent_at is not null;

create or replace function public.welcome_eligible(u auth.users) returns boolean
language sql stable as $$
  select coalesce(u.email, '') <> '' and u.email_confirmed_at is not null
     and not coalesce(u.is_anonymous, false) and u.deleted_at is null
$$;
revoke all on function public.welcome_eligible(auth.users) from public, anon, authenticated;

create or replace function public.tg_queue_welcome() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if welcome_eligible(new) and (tg_op = 'INSERT' or not welcome_eligible(old)) then
    insert into welcome_emails (user_id) values (new.id) on conflict do nothing;
  end if;
  return null;
exception when others then  -- an email must never stop someone signing up
  raise warning 'welcome not queued: %', sqlerrm;
  return null;
end $$;
revoke all on function public.tg_queue_welcome() from public, anon, authenticated;

create trigger welcome_queue
  after insert or update of email, email_confirmed_at, is_anonymous on auth.users
  for each row execute function public.tg_queue_welcome();
