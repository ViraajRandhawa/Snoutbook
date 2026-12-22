-- T7: 30-day cooldown on username changes.
begin;
select plan(6);

insert into auth.users (id, instance_id, aud, role, email)
values
  ('00000000-0000-0000-0000-0000000003a1', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 't7a@example.test'),
  ('00000000-0000-0000-0000-0000000003b2', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 't7b@example.test');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000003a1","role":"authenticated"}';
select is(set_username('maya_one'), 'ok', 'first pick succeeds');
select is(set_username('maya_one'), 'ok', 'saving the same name again succeeds');

reset role; set local request.jwt.claims = '';
update profiles set username_set_at = now() - interval '10 days'
 where id = '00000000-0000-0000-0000-0000000003a1';

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000003a1","role":"authenticated"}';
select is(set_username('maya_two'), 'too_soon', 'blocked at 10 days (30-day cooldown)');

reset role; set local request.jwt.claims = '';
update profiles set username_set_at = now() - interval '30 days 1 minute'
 where id = '00000000-0000-0000-0000-0000000003a1';

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000003a1","role":"authenticated"}';
select is(set_username('maya_two'), 'ok', 'allowed after 30 days');
select is(set_username('admin'), 'reserved', 'reserved rules still apply');

set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000003b2","role":"authenticated"}';
select is(set_username('maya_one'), 'ok', 'old username is free after change');

select * from finish();
rollback;
