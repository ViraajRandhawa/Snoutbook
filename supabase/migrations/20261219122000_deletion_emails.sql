-- T10: queue a branded confirmation email when an account is deleted.
-- Columns match ai-service/app/admin/supa/welcome.py's queue contract.
-- The sender clears `email` to NULL as soon as the message is sent (or after
-- max attempts) so no deleted user's address is retained.

create table if not exists public.deletion_emails (
  id          bigint generated always as identity primary key,
  email       text,
  queued_at   timestamptz not null default now(),
  next_try_at timestamptz not null default now(),
  attempts    int not null default 0,
  last_error  text,
  sent_at     timestamptz
);
alter table public.deletion_emails enable row level security;
revoke all on table public.deletion_emails from public, anon, authenticated;

create or replace function public.delete_my_account() returns void
language plpgsql security definer set search_path = public, auth as $$
declare
  me uuid := auth.uid();
  v_email text;
begin
  if me is null then raise exception 'sign in first' using errcode = '42501'; end if;
  select u.email into v_email
    from auth.users u
   where u.id = me
     and u.email_confirmed_at is not null
     and coalesce(btrim(u.email), '') <> '';
  if v_email is not null then
    insert into public.deletion_emails (email) values (v_email);
  end if;
  -- archived/deleted dogs of mine keep nobody's name either
  update dogs set deleted_by = null where deleted_by = me;
  delete from auth.users where id = me;
end $$;

revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;
