begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(14);

insert into auth.users (id) values ('00000000-0000-0000-0000-00000000000a'), ('00000000-0000-0000-0000-00000000000b');
insert into dogs (id, name, sex, age_band, ear_notch, kind, registered_by) values
  ('d1', 'Bruno', 'male', 'adult', 'no', 'street', '00000000-0000-0000-0000-00000000000a'),
  ('d2', 'Kalu', 'male', 'adult', 'no', 'street', '00000000-0000-0000-0000-00000000000a'),
  ('d3', 'Moti', 'female', 'adult', 'no', 'street', '00000000-0000-0000-0000-00000000000a');
insert into dog_photos (id, dog_id, type, storage_path) values
  ('p1', 'd1', 'body', 'd1/p1.jpg'), ('p2', 'd2', 'body', 'd2/p2.jpg'), ('p3', 'd3', 'body', 'd3/p3.jpg');
insert into comments (id, dog_id, body, author_name) values
  ('c1', 'd1', 'hi', 'A'), ('c2', 'd2', 'hi', 'A'), ('c3', 'd2', 'rude', 'B'), ('c4', 'd3', 'hi', 'A');
insert into map_pins (dog_id, cell, kind, name) values ('d1', 'tdr1v9q7', 'street', 'Bruno');
insert into meets (uid, dog_id) values ('00000000-0000-0000-0000-00000000000b', 'd1');
insert into reports (id, target_type, dog_id, comment_id, body_snapshot, reason) values
  ('r1', 'comment', 'd2', 'c3', 'rude', 'other'),
  ('r2', 'dog', 'd3', null, '', 'other');

-- a dry run changes nothing
select is((public.erase_dog('d1', true))->'deleted', '{"mapPins":1,"meets":1,"photos":1,"comments":1,"dogs":1}'::jsonb, 'dry run counts');
select is((select count(*)::int from dogs where id = 'd1'), 1, 'dry run kept the dog');
select is((select count(*)::int from map_pins), 1, 'dry run kept the pin');

-- plain erase: everything goes
select is((public.erase_dog('d1'))->'held_by_dog_report', 'false'::jsonb, 'd1 not held');
select is((select count(*)::int from dogs where id = 'd1'), 0, 'd1 gone');
select is((select count(*)::int from meets), 0, 'meets gone');

-- a reported comment keeps a tombstone
select is((public.erase_dog('d2'))->'held_comments', '["c3"]'::jsonb, 'c3 held');
select is((select status from dogs where id = 'd2'), 'deleted', 'd2 tombstone');
select is((select array_agg(id)::text from comments where dog_id = 'd2'), '{c3}', 'only c3 left');
select is((select count(*)::int from dog_photos where dog_id = 'd2'), 0, 'd2 photos gone');

-- an open report on the dog holds everything for the reviewer
select is((public.erase_dog('d3'))->'held_by_dog_report', 'true'::jsonb, 'd3 held');
select is((select deleted_by::text || '/' || coalesce(registered_by::text, '-') from dogs where id = 'd3'),
          '00000000-0000-0000-0000-00000000000a/-', 'registrant moved to deleted_by');

-- push caps
select is((select array_agg(public.push_take('nearNew_tdr1v', 3)) from generate_series(1, 4)),
          '{t,t,t,f}'::boolean[], 'three a day');
set local role authenticated;
select throws_ok($$ select public.push_take('x', 1) $$, '42501', null, 'clients cannot take pushes');
reset role;

select * from finish();
rollback;
