-- T8: deleting a dog reverses add, meet, and owner bonus points, and recount_scores() fixes drift.
begin;
select plan(8);

insert into auth.users (id, instance_id, aud, role, email)
values
  ('00000000-0000-0000-0000-0000000008a1', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 't8owner@example.test'),
  ('00000000-0000-0000-0000-0000000008b2', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 't8scan@example.test');

insert into profiles (id, display_name) values
  ('00000000-0000-0000-0000-0000000008a1', 'Owner'),
  ('00000000-0000-0000-0000-0000000008b2', 'Scanner');

insert into dogs (id, name, status, sex, age_band, ear_notch, registered_by) values
  ('t8-dog-1', 'Biscuit', 'active', 'unknown', 'adult', 'unsure', '00000000-0000-0000-0000-0000000008a1'),
  ('t8-dog-2', 'Milo', 'active', 'unknown', 'adult', 'unsure', '00000000-0000-0000-0000-0000000008a1');

select board_record_add('00000000-0000-0000-0000-0000000008a1', 't8-dog-1');
select board_record_add('00000000-0000-0000-0000-0000000008a1', 't8-dog-2');
select board_record_meet('00000000-0000-0000-0000-0000000008b2', 't8-dog-1', '00000000-0000-0000-0000-0000000008a1', null);

-- Owner: 10 (dog1) + 10 (dog2) + 3 (dog1 meet bonus) = 23 pts, 2 added.
-- Scanner: 5 + 10 (first) = 15 pts, 1 met.
select is((select points from scores where uid = '00000000-0000-0000-0000-0000000008a1'), 23, 'owner starts at 23 points');
select is((select points from scores where uid = '00000000-0000-0000-0000-0000000008b2'), 15, 'scanner starts at 15 points');

-- Marking dog 1 deleted reverses dog 1's add (+10), owner bonus (+3), and scanner meet (+15).
update dogs set status = 'deleted' where id = 't8-dog-1';
select is((select points from scores where uid = '00000000-0000-0000-0000-0000000008a1'), 10, 'owner drops to 10 points after delete');
select is((select added from scores where uid = '00000000-0000-0000-0000-0000000008a1'), 1, 'owner drops to 1 added');
select is((select points from scores where uid = '00000000-0000-0000-0000-0000000008b2'), 0, 'scanner drops to 0 points');
select is((select met from scores where uid = '00000000-0000-0000-0000-0000000008b2'), 0, 'scanner drops to 0 met');

-- erase_dog is idempotent (no double-subtract) and also handles direct erase.
select erase_dog('t8-dog-1');
select is((select points from scores where uid = '00000000-0000-0000-0000-0000000008a1'), 10, 'erase_dog does not double-subtract');

-- Backfill recount_scores() repairs drifted totals.
update scores set points = 999, added = 99 where uid = '00000000-0000-0000-0000-0000000008a1';
select recount_scores();
select is((select points from scores where uid = '00000000-0000-0000-0000-0000000008a1'), 10, 'recount_scores repairs drift');

select * from finish();
rollback;
