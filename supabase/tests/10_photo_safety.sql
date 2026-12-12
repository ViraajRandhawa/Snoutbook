-- Photo safety (20261210000300, ADR-0052): server-stored photos only, checked heroes and
-- thumbnails, held photos hidden, reports that hold a photo, and the release.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(33);

insert into auth.users (id) values
  ('00000000-0000-0000-0000-00000000000a'), ('00000000-0000-0000-0000-00000000000b'),
  ('00000000-0000-0000-0000-00000000000c'), ('00000000-0000-0000-0000-00000000000d'),
  ('00000000-0000-0000-0000-00000000000e');
-- reporters' accounts are old enough to count (20261211100700, M33)
update auth.users set created_at = now() - interval '30 days';
-- what the AI service leaves behind for a's photos: k1 clean, h1 borderline, x1 refused
insert into storage.objects (bucket_id, name, owner_id, metadata) values
  ('dog-photos', 'd1/k1.jpg', null, '{"size": 1000}'),
  ('dog-photos', 'd1/k2.jpg', null, '{"size": 1000}'),
  ('dog-photos-held', 'd1/h1.jpg', null, '{"size": 1000}'),
  ('dog-photos', 'new9/q1.jpg', null, '{"size": 1000}');
insert into photo_checks (photo_id, dog_id, uid, verdict, score, model_id) values
  ('k1', 'd1', '00000000-0000-0000-0000-00000000000a', 'ok', 0.01, 'm'),
  ('k2', 'd1', '00000000-0000-0000-0000-00000000000a', 'ok', 0.02, 'm'),
  ('h1', 'd1', '00000000-0000-0000-0000-00000000000a', 'held', 0.5, 'm'),
  ('x1', 'd1', '00000000-0000-0000-0000-00000000000a', 'rejected', 0.97, 'm'),
  ('q1', 'new9', '00000000-0000-0000-0000-00000000000b', 'ok', 0.01, 'm');
insert into image_checks (sha256, uid, score) values
  (encode(sha256(convert_to('HERO', 'UTF8')), 'hex'), '00000000-0000-0000-0000-00000000000a', 0.01),
  (encode(sha256(convert_to('THUMB', 'UTF8')), 'hex'), '00000000-0000-0000-0000-00000000000a', 0.01);

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000a","role":"authenticated"}';

-- registering
select throws_ok($$select register_dog('{"id":"d1","name":"Moti","sex":"female","age_band":"adult","ear_notch":"yes",
  "kind":"street","photo_base64":"HERO"}', '[{"id":"h1"},{"id":"k1"}]')$$,
  'P0451', null, 'a held photo can''t be the key photo');
select throws_ok($$select register_dog('{"id":"d1","name":"Moti","sex":"female","age_band":"adult","ear_notch":"yes",
  "kind":"street","photo_base64":"HERO"}', '[{"id":"k1"},{"id":"x1"}]')$$,
  'P0452', null, 'a refused photo is refused as such');
select throws_ok($$select register_dog('{"id":"d1","name":"Moti","sex":"female","age_band":"adult","ear_notch":"yes",
  "kind":"street","photo_base64":"UNCHECKED"}', '[{"id":"k1"},{"id":"k2"}]')$$,
  'P0452', null, 'a hero the filter never saw is refused');
select throws_ok($$select register_dog('{"id":"d1","name":"Moti","sex":"female","age_band":"adult","ear_notch":"yes",
  "kind":"street","photo_base64":"HERO"}', '[{"id":"k1"},{"id":"k2"}]', '{"cell":"tdr1v9xy","thumb":"UNCHECKED"}')$$,
  'P0452', null, 'so is a map thumbnail');
select is(register_dog('{"id":"d1","name":"Moti","sex":"female","age_band":"adult","ear_notch":"yes",
  "kind":"street","photo_base64":"HERO"}', '[{"id":"k1"},{"id":"h1"}]', '{"cell":"tdr1v9xy","thumb":"THUMB"}'),
  'd1', 'checked photos, hero and thumbnail register');
select is((select count(*)::int from dog_photos where dog_id = 'd1'), 1, 'the owner doesn''t see the held photo either');
select lives_ok($$select add_dog_photo('d1', '{"id":"k2"}')$$, 'a clean photo is added');
select throws_ok($$update dogs set primary_photo_id = 'h1' where id = 'd1'$$, 'P0451', null,
  'a held photo can''t become the key photo later');
select throws_ok($$update dogs set photo_base64 = 'UNCHECKED' where id = 'd1'$$, 'P0452', null,
  'a new hero must be checked');
select lives_ok($$update dogs set photo_base64 = null, name = 'Moti' where id = 'd1'$$, 'clearing it is fine');
select lives_ok($$update dogs set photo_base64 = 'HERO' where id = 'd1'$$, 'a checked one is fine');
select throws_ok($$update map_pins set thumb = 'UNCHECKED' where dog_id = 'd1'$$, 'P0452', null,
  'a new thumbnail must be checked');
select throws_ok($$select * from photo_checks$$, '42501', null, 'checks are the service''s');
select throws_ok($$insert into image_checks (sha256, score) values (repeat('0', 64), 0)$$, '42501', null,
  'a client can''t vouch for its own image');

-- what the service sees
reset role; set local request.jwt.claims = '';
select is((select reason || '|' || (moved_at is not null)::text from photo_holds where photo_id = 'h1'),
  'filter|true', 'the borderline photo is attached held, its bytes already private');
select ok(exists (select 1 from change_log where tbl = 'dog_photos' and id = 'h1'), 'the index hears of the hold');

-- drafts: the service owns the object, the person who sent it may still discard it.
-- The Storage API sets this before its own delete; hosted storage refuses a bare one.
set local storage.allow_delete_query = 'true';
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000c","role":"authenticated"}';
delete from storage.objects where name = 'new9/q1.jpg';
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000b","role":"authenticated"}';
select is((select count(*)::int from storage.objects where name = 'new9/q1.jpg'), 1,
  'b sees its draft (c''s delete did nothing)');
delete from storage.objects where name = 'new9/q1.jpg';
reset role; set local request.jwt.claims = '';
select is((select count(*)::int from storage.objects where name = 'new9/q1.jpg'), 0, 'b discarded the draft');

-- reports: b and c report the key photo; under three nothing happens
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000b","role":"authenticated"}';
select throws_ok($$insert into reports (id, target_type, dog_id, photo_id, body_snapshot, reason)
  values ('r0', 'photo', 'd1', 'nope', 'x', 'sexual')$$, '23503', null, 'a photo report names a photo of the dog');
select lives_ok($$insert into reports (id, target_type, dog_id, photo_id, body_snapshot, reason)
  values ('r1', 'photo', 'd1', 'k1', 'x', 'sexual')$$, 'b reports the key photo');
select lives_ok($$insert into reports (id, target_type, dog_id, photo_id, body_snapshot, reason)
  values ('r1b', 'photo', 'd1', 'k1', 'x', 'other')$$, 'b again');
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000c","role":"authenticated"}';
select lives_ok($$insert into reports (id, target_type, dog_id, body_snapshot, reason)
  values ('r2', 'dog', 'd1', 'x', 'sexual')$$, 'c reports the dog as sexual');
select is((select count(*)::int from dog_photos where id = 'k1'), 1, 'two people: still shown');
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000d","role":"authenticated"}';
select lives_ok($$insert into reports (id, target_type, dog_id, photo_id, body_snapshot, reason)
  values ('r3', 'photo', 'd1', 'k1', 'x', 'sexual')$$, 'd reports it');
select is((select count(*)::int from dog_photos where id = 'k1'), 0, 'three people: hidden at once');
select is((select coalesce(photo_base64, 'none') from dogs where id = 'd1'), 'none', 'the hero goes with it');
select is((select coalesce(thumb, 'none') from map_pins where dog_id = 'd1'), 'none', 'and the map thumbnail');

reset role; set local request.jwt.claims = '';
select is((select photo_id from reports where id = 'r2'), 'k1', 'a dog reported as sexual reports its key photo');
select is((select photo_base64 || '|' || thumb from held_heroes where dog_id = 'd1'), 'HERO|THUMB',
  'the hero and thumbnail are kept for the review');

-- a trusted reviewer holds with one report
insert into trusted_reviewers (uid) values ('00000000-0000-0000-0000-00000000000e');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000e","role":"authenticated"}';
insert into reports (id, target_type, dog_id, photo_id, body_snapshot, reason)
  values ('r4', 'photo', 'd1', 'k2', 'x', 'sexual');
reset role; set local request.jwt.claims = '';
select is((select reason from photo_holds where photo_id = 'k2'), 'reviewer', 'one trusted report holds a photo');

-- approving k1 brings everything back
select ok(release_photo('k1'), 'released');
select is((select photo_base64 from dogs where id = 'd1') || '|' || (select thumb from map_pins where dog_id = 'd1'),
  'HERO|THUMB', 'hero and thumbnail are back');
select is((select count(*)::int from reports where photo_id = 'k1' and handled_at is null), 0,
  'its reports are handled');

select * from finish();
rollback;
