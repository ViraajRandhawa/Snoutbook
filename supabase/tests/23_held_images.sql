-- M37: a held hero can't be written back by its owner; release lets it back, reject doesn't.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(7);

insert into auth.users (id) values ('00000000-0000-0000-0000-0000000000aa');
insert into dogs (id, name, sex, age_band, ear_notch, kind, registered_by, photo_base64) values
  ('dH', 'Moti', 'female', 'adult', 'yes', 'street', '00000000-0000-0000-0000-0000000000aa', 'SEVSTw==');
insert into dog_photos (id, dog_id, type, storage_path) values
  ('h1', 'dH', 'body', 'dH/h1.jpg'), ('h2', 'dH', 'body', 'dH/h2.jpg');
update dogs set primary_photo_id = 'h1' where id = 'dH';
-- The owner sends the same hero through the filter again, and a new one.
insert into image_checks (sha256, uid, score) values
  (encode(sha256(convert_to('SEVSTw==', 'UTF8')), 'hex'), '00000000-0000-0000-0000-0000000000aa', 0.1),
  (encode(sha256(convert_to('TkVX', 'UTF8')), 'hex'), '00000000-0000-0000-0000-0000000000aa', 0.1);
select ok(hold_photo('h1', 'admin'), 'the key photo is held');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000aa","role":"authenticated"}';
select throws_ok($$update dogs set photo_base64 = 'SEVSTw==' where id = 'dH'$$, 'P0452', null,
  'the held hero can''t be put back');
select lives_ok($$update dogs set photo_base64 = 'TkVX' where id = 'dH'$$, 'another checked hero is fine');

reset role; set local request.jwt.claims = '';
select ok(release_photo('h1'), 'released');
select is((select count(*)::int from refused_images where photo_id = 'h1'), 0, 'a released hero is allowed again');

update dogs set primary_photo_id = 'h2', photo_base64 = 'SEVSTw==' where id = 'dH';
select ok(hold_photo('h2', 'admin'), 'the new key photo is held');
delete from held_heroes where photo_id = 'h2';
delete from dog_photos where id = 'h2';
select is((select count(*)::int from refused_images where photo_id = 'h2'), 1, 'a rejected hero stays refused');

select * from finish();
rollback;
