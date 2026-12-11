-- M8: an archived dog keeps its pin, hidden from others. M35: signed-out readers see
-- street dogs' pins only.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(8);

insert into auth.users (id) values
  ('00000000-0000-0000-0000-0000000000a1'), ('00000000-0000-0000-0000-0000000000b1');
insert into dogs (id, name, sex, age_band, ear_notch, kind, registered_by) values
  ('ps', 'Street', 'male', 'adult', 'no', 'street', '00000000-0000-0000-0000-0000000000a1'),
  ('pp', 'Pet', 'male', 'adult', 'no', 'pet', '00000000-0000-0000-0000-0000000000a1');
insert into map_pins (dog_id, cell, kind, name) values
  ('ps', 'tdr1v9xy', 'street', 'Street'), ('pp', 'tdr1v9xz', 'pet', 'Pet');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}';
update dogs set status = 'archived' where id = 'ps';
select is((select count(*) from map_pins where dog_id = 'ps'), 1::bigint, 'archiving keeps the pin (M8)');
update dogs set status = 'active' where id = 'ps';
select is((select cell from map_pins where dog_id = 'ps'), 'tdr1v9xy', 'and Undo finds it where it was');
update dogs set status = 'archived' where id = 'ps';

set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000b1","role":"authenticated"}';
select is((select count(*) from map_pins where dog_id = 'ps'), 0::bigint, 'others don''t see an archived dog''s pin');
select is((select count(*) from map_pins_between('tdr', 'tds')), 1::bigint, 'nor does the map query');
select is((select count(*) from map_pins where dog_id = 'pp'), 1::bigint, 'signed in, a pet pin shows');

reset role;
update dogs set status = 'active' where id = 'ps';
set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
select is((select count(*) from map_pins where dog_id = 'ps'), 1::bigint, 'signed out, a street pin shows');
select is((select count(*) from map_pins where dog_id = 'pp'), 0::bigint, 'but no pet pin (M35)');

reset role;
set local request.jwt.claims = '';
update dogs set status = 'deleted', deleted_at = now() where id = 'pp';
select is((select count(*) from map_pins where dog_id = 'pp'), 0::bigint, 'a deleted dog loses its pin');

select * from finish();
rollback;
