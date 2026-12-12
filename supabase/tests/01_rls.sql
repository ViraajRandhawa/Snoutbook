-- Row level security and the write guards, as test/firestore.rules tests did for Firestore.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(25);

-- people: a registers dogs, b is a neighbour
insert into auth.users (id) values
  ('00000000-0000-0000-0000-00000000000a'), ('00000000-0000-0000-0000-00000000000b');
insert into dogs (id, name, sex, age_band, ear_notch, kind, approx_geohash, registered_by) values
  ('dogA', 'Bruno', 'male', 'adult', 'no', 'street', 'tdr1v', '00000000-0000-0000-0000-00000000000a'),
  ('dogArch', 'Old', 'male', 'adult', 'no', 'street', 'tdr1v', '00000000-0000-0000-0000-00000000000a');
update dogs set status = 'archived' where id = 'dogArch';
insert into map_pins (dog_id, cell) values ('dogA', 'tdr1v9xy');
insert into scan_receipts (scan_id, uid) values ('s1', '00000000-0000-0000-0000-00000000000a');

-- anonymous visitors (the web dog page) see active dogs only
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select is((select count(*) from dogs), 1::bigint, 'anon sees the active dog only');
select is((select count(*) from map_pins), 1::bigint, 'anon reads the pins of active dogs (ADR-0051)');

-- b, a neighbour
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000b","role":"authenticated"}';
select is((select count(*) from dogs), 1::bigint, 'b does not see a''s archived dog');
select throws_ok($$insert into dogs (id, name, sex, age_band, ear_notch, registered_by)
  values ('x', 'X', 'male', 'adult', 'no', auth.uid())$$, '42501', null, 'no direct dog insert');
update dogs set name = 'Mine' where id = 'dogA';
select is((select name from dogs where id = 'dogA'), 'Bruno', 'b cannot rename a''s dog');
select throws_ok($$insert into map_pins (dog_id, cell) values ('dogA', 'tdr1v9xz')
  on conflict (dog_id) do update set cell = excluded.cell$$, '42501', null, 'b cannot move a''s pin');
select throws_ok($$insert into comments (id, dog_id, body, author_name, author_id)
  values ('c0', 'dogA', 'x', 'Bee', '00000000-0000-0000-0000-00000000000a')$$, '42501', null, 'b cannot write as a');
insert into comments (id, dog_id, body, author_name) values ('c1', 'dogA', 'good boy', 'Bee');
select is((select author_id::text from comments where id = 'c1'), '00000000-0000-0000-0000-00000000000b',
  'the comment''s author is the caller');
select throws_ok($$insert into comments (dog_id, body, author_name) values ('dogArch', 'hi', 'Bee')$$,
  '23514', null, 'no comments on an archived dog');
select throws_ok($$update comments set body = 'edited' where id = 'c1'$$, '42501', null, 'comments are not edited');
select lives_ok($$update comments set body = '' where id = 'c1'$$, 'the author leaves a tombstone');
select ok((select deleted_at is not null from comments where id = 'c1'), 'tombstone is stamped by the server');
select lives_ok($$insert into reports (id, target_type, dog_id, body_snapshot, reason)
  values ('r1', 'dog', 'dogA', 'x', 'spam')$$, 'b reports a dog');
select throws_ok($$select * from reports$$, '42501', null, 'reports are not readable by clients');
select throws_ok($$select * from scan_receipts$$, '42501', null, 'receipts are service only');
select throws_ok($$update scores set points = 999$$, '42501', null, 'scores are service written');
insert into push_devices (token, platform) values ('tok-bbbbbbbb', 'ios');
insert into push_cells (token, kind, cell)
  select 'tok-bbbbbbbb', 'nearNew', c from unnest(array['tdr1b','tdr1c','tdr1d','tdr1e','tdr1f','tdr1g','tdr1h','tdr1j','tdr1k']) c;
select throws_ok($$insert into push_cells values ('tok-bbbbbbbb', 'nearNew', 'tdr1m')$$, 'P0429', null,
  'at most nine cells a kind (#80)');

-- a, the registrant
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000a","role":"authenticated"}';
select throws_ok($$update dogs set status = 'deleted' where id = 'dogA'$$, '42501', null, 'only the service deletes');
select throws_ok($$update dogs set registered_by = null where id = 'dogA'$$, '42501', null,
  'registered_by is not client writable');
select throws_ok($$insert into map_pins (dog_id, cell) values ('dogArch', 'tdr1v9xz')$$, '23514', null,
  'no pin for an archived dog');
update dogs set name = 'Bruno II' where id = 'dogA';
select is((select name from map_pins where dog_id = 'dogA'), 'Bruno II', 'the pin follows a rename');

-- account deletion: a goes
reset role;
set local request.jwt.claims = '';
select is((select reporter_id::text from reports where id = 'r1'), '00000000-0000-0000-0000-00000000000b',
  'the reporter is the caller');
update comments set author_id = '00000000-0000-0000-0000-00000000000a', deleted_at = null, body = 'kept' where id = 'c1';
delete from auth.users where id = '00000000-0000-0000-0000-00000000000a';
select ok((select registered_by is null from dogs where id = 'dogA'), 'the dog loses its registrant');
select is((select count(*) from map_pins), 0::bigint, 'and its pin');
select is((select author_name || '|' || body from comments where id = 'c1'), 'a neighbor|', 'comments become tombstones');

select * from finish();
rollback;
