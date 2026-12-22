-- sb43: Supabase keeps the password of the FIRST sign-up with an address. Whoever that
-- was must not keep a way in once the owner of the mailbox confirms it.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(7);

insert into auth.users (id, email, encrypted_password, email_confirmed_at, confirmation_sent_at) values
  ('00000000-0000-0000-0000-0000000043a1', 'owner43@example.test', crypt('first-persons', gen_salt('bf', 4)), null, now()),
  ('00000000-0000-0000-0000-0000000043b2', 'in43@example.test', crypt('kept', gen_salt('bf', 4)), now(), null),
  ('00000000-0000-0000-0000-0000000043c3', 'admin43@example.test', crypt('from-admin', gen_salt('bf', 4)), null, null);

select is(
  (select encrypted_password = crypt('first-persons', encrypted_password) from auth.users
    where id = '00000000-0000-0000-0000-0000000043a1'),
  true, 'before: the first person''s password is on the unconfirmed account');

-- What the auth server does when the link in the mail is opened.
update auth.users set email_confirmed_at = now(), confirmation_token = ''
 where id = '00000000-0000-0000-0000-0000000043a1';
select is(
  (select coalesce(encrypted_password, '') from auth.users where id = '00000000-0000-0000-0000-0000000043a1'),
  '', 'once the owner confirms, the first person''s password is gone');

-- Set a password, in the app or on the website.
update auth.users set encrypted_password = crypt('owners', gen_salt('bf', 4))
 where id = '00000000-0000-0000-0000-0000000043a1';
select is(
  (select encrypted_password = crypt('owners', encrypted_password) from auth.users
    where id = '00000000-0000-0000-0000-0000000043a1'),
  true, 'the password the owner sets works');
update auth.users set email = 'new43@example.test', email_confirmed_at = now() + interval '1 second'
 where id = '00000000-0000-0000-0000-0000000043a1';
select is(
  (select encrypted_password = crypt('owners', encrypted_password) from auth.users
    where id = '00000000-0000-0000-0000-0000000043a1'),
  true, 'a later change of address keeps it');

select is(
  (select encrypted_password = crypt('kept', encrypted_password) from auth.users
    where id = '00000000-0000-0000-0000-0000000043b2'),
  true, 'an account created confirmed keeps its password');
update auth.users set last_sign_in_at = now() where id = '00000000-0000-0000-0000-0000000043b2';
select is(
  (select encrypted_password = crypt('kept', encrypted_password) from auth.users
    where id = '00000000-0000-0000-0000-0000000043b2'),
  true, 'and signing in changes nothing');

-- Supabase's admin "create user" with auto confirm: no mail, confirmed in a second step.
update auth.users set email_confirmed_at = now(), confirmation_token = ''
 where id = '00000000-0000-0000-0000-0000000043c3';
select is(
  (select encrypted_password = crypt('from-admin', encrypted_password) from auth.users
    where id = '00000000-0000-0000-0000-0000000043c3'),
  true, 'an account an admin creates with a password keeps it');

select * from finish();
rollback;
