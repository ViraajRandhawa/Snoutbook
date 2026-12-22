-- T10: delete_my_account queues a deletion confirmation email for confirmed users only.
begin;
select plan(4);

insert into auth.users (id, instance_id, aud, role, email, email_confirmed_at)
values
  ('00000000-0000-0000-0000-0000000010a1', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'gone@example.test', now()),
  ('00000000-0000-0000-0000-0000000010b2', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'unconfirmed@example.test', null);

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000010a1","role":"authenticated"}';
select lives_ok($$select delete_my_account()$$, 'confirmed user deletes account');

set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000010b2","role":"authenticated"}';
select lives_ok($$select delete_my_account()$$, 'unconfirmed user deletes account');

reset role; set local request.jwt.claims = '';
select is((select count(*) from public.deletion_emails where email = 'gone@example.test'), 1::bigint,
  'confirmed email is queued for deletion confirmation');
select is((select count(*) from public.deletion_emails where email = 'unconfirmed@example.test'), 0::bigint,
  'unconfirmed email is not queued');

select * from finish();
rollback;
