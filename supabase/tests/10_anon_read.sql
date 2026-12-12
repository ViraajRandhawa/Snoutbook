-- ADR-0051: somebody without an account reads what the public screens show and nothing else,
-- and writes nothing at all.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(15);

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000c1', 'c1@example.com'),
  ('00000000-0000-0000-0000-0000000000c2', 'c2@example.com');
insert into profiles (id, display_name) values
  ('00000000-0000-0000-0000-0000000000c1', 'Asha'),
  ('00000000-0000-0000-0000-0000000000c2', 'Ravi');
insert into dogs (id, name, sex, age_band, ear_notch, kind, approx_geohash, registered_by) values
  ('anonSeen', 'Bruno', 'male', 'adult', 'no', 'street', 'tdr1v', '00000000-0000-0000-0000-0000000000c1'),
  ('anonGone', 'Old', 'male', 'adult', 'no', 'street', 'tdr1v', '00000000-0000-0000-0000-0000000000c1');
insert into map_pins (dog_id, cell) values ('anonSeen', 'tdr1v9xy'), ('anonGone', 'tdr1v9xz');
insert into comments (id, dog_id, body, author_id, author_name) values
  ('anonC1', 'anonSeen', 'good boy', '00000000-0000-0000-0000-0000000000c2', 'Ravi'),
  ('anonC2', 'anonGone', 'gone', '00000000-0000-0000-0000-0000000000c2', 'Ravi');
insert into dog_scores (dog_id, scans) values ('anonSeen', 3), ('anonGone', 1);
insert into scores (uid, points) values
  ('00000000-0000-0000-0000-0000000000c1', 7), ('00000000-0000-0000-0000-0000000000c2', 0);
update dogs set status = 'archived' where id = 'anonGone';

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';

select results_eq($$select dog_id from map_pins where dog_id like 'anon%'$$, array['anonSeen'],
  'pins of visible dogs only');
select results_eq($$select id from comments where id like 'anon%'$$, array['anonC1'],
  'comments on visible dogs only');
select results_eq($$select dog_id from dog_scores where dog_id like 'anon%'$$, array['anonSeen'],
  'the dog board hides archived dogs');
select results_eq($$select points from scores where uid::text like '%0000000000c_'$$, array[7],
  'the pack board shows people with points');
select results_eq($$select display_name from profiles where id::text like '%0000000000c_'$$, array['Asha'],
  'a name only for somebody with a visible dog');
select throws_ok($$select legacy_uid from profiles$$, '42501', null, 'no other profile column');

-- Everything anon may read, as a closed list: a new grant must be added here on purpose.
select results_eq(
  $$select c.relname::text collate "default" from pg_class c join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relkind in ('r', 'v', 'm', 'p')
       and has_any_column_privilege('anon', c.oid, 'select') order by c.relname$$,
  array['breeds', 'comments', 'dog_photos', 'dog_scores', 'dogs', 'map_pins', 'profiles', 'scores'],
  'anon reads (some columns of) these tables, and no others');
select is(
  (select count(*)::int from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind in ('r', 'v', 'm', 'p')
      and (has_table_privilege('anon', c.oid, 'insert') or has_table_privilege('anon', c.oid, 'update')
           or has_table_privilege('anon', c.oid, 'delete') or has_any_column_privilege('anon', c.oid, 'insert')
           or has_any_column_privilege('anon', c.oid, 'update'))),
  0, 'anon can write no table');

select throws_ok($$insert into comments (dog_id, body, author_name) values ('anonSeen', 'x', 'x')$$,
  '42501', null, 'no comment');
select throws_ok($$update dogs set name = 'x' where id = 'anonSeen'$$, '42501', null, 'no edit');
select throws_ok($$delete from map_pins$$, '42501', null, 'no delete');
select throws_ok($$select public.register_dog('{}'::jsonb, '[]'::jsonb, null)$$, '42501', null,
  'no registering');
select throws_ok($$select * from consents$$, '42501', null, 'private tables stay private');
select throws_ok($$select * from push_devices$$, '42501', null, 'push devices stay private');
select throws_ok(
  $$insert into storage.objects (bucket_id, name) values ('dog-photos', 'x/y.jpg')$$,
  '42501', null, 'no upload');

select * from finish();
rollback;
