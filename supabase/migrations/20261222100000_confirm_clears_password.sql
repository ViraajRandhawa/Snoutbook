-- sb43: a password set before the email was confirmed must not survive the confirmation.
--
-- Supabase Auth does not update an unconfirmed account when its address signs up again:
-- it keeps the first password. So someone who signs up first with another person's
-- address knows the password of the account that person later confirms. The website's
-- link page and the app ask for the password again after confirming, but the page or the
-- app can be closed before that, or the link opened by something that never asks.
--
-- Here the database guarantees it: when an address is confirmed for the first time, the
-- password from before is dropped. The person then sets theirs (website, app, or "Forgot
-- password?"). Only where a confirmation mail was sent (confirmation_sent_at), so not:
-- accounts inserted confirmed (Google, Apple, imports), and ones an admin creates with a
-- password and "auto confirm", which Auth inserts unconfirmed and confirms right after.
-- Nor any later change of address or password.
create or replace function public.tg_confirm_clears_password() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.encrypted_password := '';
  return new;
end $$;

revoke all on function public.tg_confirm_clears_password() from public, anon, authenticated;

drop trigger if exists confirm_clears_password on auth.users;
create trigger confirm_clears_password
  before update of email_confirmed_at on auth.users
  for each row
  when (old.email_confirmed_at is null
        and old.confirmation_sent_at is not null
        and new.email_confirmed_at is not null
        and coalesce(old.encrypted_password, '') <> ''
        and new.encrypted_password is not distinct from old.encrypted_password)
  execute function public.tg_confirm_clears_password();
