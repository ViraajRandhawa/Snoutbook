-- H18: caps and records only the server deletes.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(10);

insert into auth.users (id) values ('00000000-0000-0000-0000-00000000000a');
insert into dogs (id, name, sex, age_band, ear_notch, kind, approx_geohash, registered_by) values
  ('dogA', 'Bruno', 'male', 'adult', 'no', 'street', 'tdr1v', '00000000-0000-0000-0000-00000000000a');
insert into map_pins (dog_id, cell) values ('dogA', 'tdr1v9xy');
insert into profiles (id, display_name) values ('00000000-0000-0000-0000-00000000000a', 'Ana');
insert into consents (user_id) values ('00000000-0000-0000-0000-00000000000a');
insert into meets (uid, dog_id) values ('00000000-0000-0000-0000-00000000000a', 'dogA');
insert into adds (dog_id, uid) values ('dogA', '00000000-0000-0000-0000-00000000000a');
insert into pending_meets (uid) values ('00000000-0000-0000-0000-00000000000a');
insert into confirm_quota (uid, day, count) values ('00000000-0000-0000-0000-00000000000a', 1, 20);

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000a","role":"authenticated"}';
select throws_ok($$delete from meets$$, '42501', null, 'meets are not client deletable');
select throws_ok($$delete from adds$$, '42501', null, 'adds are not client deletable');
select throws_ok($$delete from pending_meets$$, '42501', null, 'pending meets are not client deletable');
select throws_ok($$delete from confirm_quota$$, '42501', null, 'the answer quota is not client deletable');
select throws_ok($$delete from scores$$, '42501', null, 'scores are not client deletable');
select throws_ok($$delete from profiles$$, '42501', null, 'profiles are not client deletable');
select throws_ok($$delete from consents$$, '42501', null, 'consents are not client deletable');
select lives_ok($$delete from map_pins where dog_id = 'dogA'$$, 'the owner still removes their pin');
reset role;
select is((select count(*) from meets) + (select count(*) from adds) + (select count(*) from confirm_quota),
  3::bigint, 'the rows are all still there');
select is((select count(*) from map_pins), 0::bigint, 'the pin is gone');

select * from finish();
rollback;
