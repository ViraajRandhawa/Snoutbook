-- change_log keeps one row per dog, photo, pin and confirmation: the newest.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(6);

insert into auth.users (id) values ('00000000-0000-0000-0000-00000000000a');
insert into dogs (id, name, sex, age_band, ear_notch, kind, registered_by) values
  ('d1', 'Moti', 'female', 'adult', 'yes', 'street', '00000000-0000-0000-0000-00000000000a'),
  ('d2', 'Kali', 'female', 'adult', 'yes', 'street', '00000000-0000-0000-0000-00000000000a');
create temp table before as select max(seq) as seq from change_log;
grant select on before to authenticated;

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000a","role":"authenticated"}';
update dogs set notes = 'one' where id = 'd1';
update dogs set notes = 'two' where id = 'd1';
insert into map_pins (dog_id, cell) values ('d1', 'tdr1wxyz');
update map_pins set cell = 'tdr1wxyb' where dog_id = 'd1';
reset role; set local request.jwt.claims = '';

select is((select count(*)::int from change_log where tbl = 'dogs' and id = 'd1'), 1, 'one row per dog');
select ok((select seq from change_log where tbl = 'dogs' and id = 'd1') > (select seq from before), 'the newest one, past a reader''s cursor');
select is((select count(*)::int from change_log where tbl = 'map_pins' and id = 'd1'), 1, 'one row per pin');
select is((select count(*)::int from change_log where tbl = 'dogs' and id = 'd2'), 1, 'another dog''s row stays');
delete from dogs where id = 'd1';
select is((select count(*)::int from change_log where tbl = 'dogs' and id = 'd1'), 1, 'a deletion is logged once');
select is((select dog_id from change_log where tbl = 'map_pins' and id = 'd1'), 'd1', 'its pin''s too');

select * from finish();
rollback;
