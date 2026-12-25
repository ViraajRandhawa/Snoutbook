-- M37: a held hero can't be written back by its owner; release lets it back, reject doesn't.
-- And each held key photo of a dog waits with its own picture, not only the first.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(16);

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

-- Two key photos of one dog, held one after the other.
insert into dog_photos (id, dog_id, type, storage_path) values
  ('h3', 'dH', 'body', 'dH/h3.jpg'), ('h4', 'dH', 'body', 'dH/h4.jpg');
update dogs set primary_photo_id = 'h3', photo_base64 = 'VEhSRUU=' where id = 'dH';
select ok(hold_photo('h3', 'admin'), 'a key photo is held');
update dogs set primary_photo_id = 'h4', photo_base64 = 'Rk9VUg==' where id = 'dH';
select ok(hold_photo('h4', 'admin'), 'and the next one');
select results_eq($$select photo_id, photo_base64 from held_heroes where dog_id = 'dH' order by 1$$,
  $$values ('h3', 'VEhSRUU='), ('h4', 'Rk9VUg==')$$, 'each waits with its own picture');
select is((select count(*)::int from refused_images where photo_id in ('h3', 'h4')), 2, 'and both are on the list');
select release_photo('h4');
select is((select photo_base64 from dogs where id = 'dH'), 'Rk9VUg==', 'the approved one is back');
select is((select count(*)::int from held_heroes where photo_id = 'h3'), 1, 'the other still waits');
delete from dog_photos where id = 'h3';
select is((select count(*)::int from held_heroes where photo_id = 'h3'), 0, 'a deleted photo leaves no copy here');

-- The map shows the key photo's thumbnail, also when an older held one is approved first.
insert into dog_photos (id, dog_id, type, storage_path) values
  ('h5', 'dH', 'body', 'dH/h5.jpg'), ('h6', 'dH', 'body', 'dH/h6.jpg');
insert into map_pins (dog_id, cell, kind, name, thumb) values ('dH', 'tdr1v9q7', 'street', 'Moti', 'T5');
update dogs set primary_photo_id = 'h5', photo_base64 = 'RklWRQ==' where id = 'dH';
select hold_photo('h5', 'admin');
update dogs set primary_photo_id = 'h6', photo_base64 = 'U0lY' where id = 'dH';
update map_pins set thumb = 'T6' where dog_id = 'dH';
select hold_photo('h6', 'admin');
select release_photo('h5');
select is((select thumb from map_pins where dog_id = 'dH'), null, 'an older photo doesn''t take the map''s place');
select release_photo('h6');
select is((select thumb from map_pins where dog_id = 'dH'), 'T6', 'the key photo''s thumbnail is back');

select * from finish();
rollback;
