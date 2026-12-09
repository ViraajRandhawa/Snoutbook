begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(7);

insert into auth.users (id) values ('00000000-0000-0000-0000-00000000000a'), ('00000000-0000-0000-0000-00000000000b');
insert into push_devices (token, user_id, platform, updated_at)
  select 'old-' || lpad(i::text, 8, '0'), '00000000-0000-0000-0000-00000000000a', 'ios', now() - make_interval(days => i)
  from generate_series(1, 10) i;
insert into push_devices (token, user_id, platform) values ('tok-bbbbbbbb', '00000000-0000-0000-0000-00000000000b', 'ios');
insert into push_cells (token, kind, cell) values ('tok-bbbbbbbb', 'nearNew', 'tdr1v');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000a","role":"authenticated"}';

-- at 10 devices, a new token makes room by dropping the oldest
select lives_ok($$select public.save_push_device('new-aaaaaaaa', 'ios', true)$$, 'eleventh device');
select is((select count(*)::int from push_devices where user_id = auth.uid()), 10, 'still ten');
select ok(not exists (select 1 from push_devices where token = 'old-00000010'), 'the oldest went');

-- saving again only updates the choice
select lives_ok($$select public.save_push_device('new-aaaaaaaa', 'ios', false)$$, 'save again');
select is((select dog_scanned from push_devices where token = 'new-aaaaaaaa'), false, 'choice updated');

-- b's token, now signed in as a on that phone: it moves, its cells go
select lives_ok($$select public.save_push_device('tok-bbbbbbbb', 'ios', true)$$, 'token moves to a');
reset role;
select is((select user_id::text || '/' || (select count(*) from push_cells where token = 'tok-bbbbbbbb')
           from push_devices where token = 'tok-bbbbbbbb'),
          '00000000-0000-0000-0000-00000000000a/0', 'now a''s, without b''s cells');

select * from finish();
rollback;
