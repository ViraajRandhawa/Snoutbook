begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(7);

-- Apple / Google: confirmed from the start
insert into auth.users (id, email, email_confirmed_at) values
  ('00000000-0000-0000-0000-0000000000e1', 'a@example.com', now());
select is((select count(*)::int from welcome_emails where user_id = '00000000-0000-0000-0000-0000000000e1'), 1,
          'a confirmed sign-up is queued');

-- email and password: only once the link is used
insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000e2', 'b@example.com');
select is((select count(*)::int from welcome_emails where user_id = '00000000-0000-0000-0000-0000000000e2'), 0,
          'an unconfirmed address waits');
update auth.users set email_confirmed_at = now() where id = '00000000-0000-0000-0000-0000000000e2';
select is((select count(*)::int from welcome_emails where user_id = '00000000-0000-0000-0000-0000000000e2'), 1,
          'confirming queues it');

-- once per user
update welcome_emails set sent_at = now();
update auth.users set email_confirmed_at = null where id = '00000000-0000-0000-0000-0000000000e2';
update auth.users set email_confirmed_at = now(), email = 'c@example.com'
 where id = '00000000-0000-0000-0000-0000000000e2';
select is((select count(*)::int from welcome_emails where sent_at is not null), 2, 'never queued again');

insert into auth.users (id) values ('00000000-0000-0000-0000-0000000000e3');
select is((select count(*)::int from welcome_emails), 2, 'no address, no welcome');

delete from auth.users where id = '00000000-0000-0000-0000-0000000000e1';
select is((select count(*)::int from welcome_emails), 1, 'the row goes with the account');

set local role authenticated;
select throws_ok($$ select * from public.welcome_emails $$, '42501', null, 'clients cannot read the queue');
reset role;

select * from finish();
rollback;
