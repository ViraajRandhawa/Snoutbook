-- The RPCs that replace Firestore batches: registering a dog, the scan quiz, review.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(23);

insert into auth.users (id) values
  ('00000000-0000-0000-0000-00000000000a'), ('00000000-0000-0000-0000-00000000000b'),
  ('00000000-0000-0000-0000-00000000000c');
insert into storage.objects (bucket_id, name, owner_id, metadata) values
  ('dog-photos', 'd1/p1.jpg', '00000000-0000-0000-0000-00000000000a', '{"size": 1000}'),
  ('dog-photos', 'd1/p2.jpg', '00000000-0000-0000-0000-00000000000b', '{"size": 1000}'),
  ('dog-photos', 'd1/p3.jpg', null, '{"size": 1000}'),
  ('dog-photos', 'd3/q1.jpg', null, '{"size": 1000}'),
  ('dog-photos', 'd3/q2.jpg', null, '{"size": 1000}');
-- the AI service stored them (photo safety, 20261210000300)
insert into photo_checks (photo_id, dog_id, uid, verdict, score, model_id) values
  ('p1', 'd1', '00000000-0000-0000-0000-00000000000a', 'ok', 0.01, 'm'),
  ('p2', 'd1', '00000000-0000-0000-0000-00000000000b', 'ok', 0.01, 'm'),
  ('p3', 'd1', '00000000-0000-0000-0000-00000000000a', 'ok', 0.01, 'm'),
  ('q1', 'd3', '00000000-0000-0000-0000-00000000000b', 'ok', 0.01, 'm'),
  ('q2', 'd3', '00000000-0000-0000-0000-00000000000b', 'ok', 0.01, 'm');

-- a registers Moti
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000a","role":"authenticated"}';
select throws_ok($$select register_dog('{"id":"d1","name":"Moti","sex":"female","age_band":"adult","ear_notch":"yes"}',
  '[{"id":"p1"},{"id":"p2"}]')$$, '23503', null, 'a photo someone else uploaded is refused');
select throws_ok($$select register_dog('{"id":"d1","name":"Moti","sex":"female","age_band":"adult","ear_notch":"yes"}',
  '[{"id":"p1"},{"id":"p9"}]')$$, '23503', null, 'a photo that was never uploaded is refused');
select is(register_dog('{"id":"d1","name":"Moti","sex":"female","age_band":"adult","ear_notch":"yes",
  "kind":"street","approx_geohash":"tdr1v","temperament_tags":["shy"]}',
  '[{"id":"p1","crop":{"x":0,"y":0,"w":1,"h":1}},{"id":"p3"}]', '{"cell":"tdr1v9xy"}'), 'd1', 'a registers Moti');
select is((select primary_photo_id || '|' || registered_by::text from dogs where id = 'd1'),
  'p1|00000000-0000-0000-0000-00000000000a', 'key photo and registrant set by the server');
select is((select count(*) from dog_photos where dog_id = 'd1'), 2::bigint, 'with its photos');
select is((select name from map_pins where dog_id = 'd1'), 'Moti', 'and its pin');
select is(register_dog('{"id":"d1","name":"Again","sex":"female","age_band":"adult","ear_notch":"yes"}', '[]'),
  'd1', 'a retry after a lost reply gets the same dog back (H1)');

-- the scan quiz: b scanned and was shown Moti
reset role; set local request.jwt.claims = '';
insert into scan_receipts (scan_id, uid, rows, area, crop_sha256, top_dog_id, top_score, model_id) values
  ('s1', '00000000-0000-0000-0000-00000000000b', '{"d1":{"score":0.8,"rank":1}}', '{}',
   encode(digest('crop'::bytea, 'sha256'), 'hex'), 'd1', 0.8, 'm1'),
  ('s2', '00000000-0000-0000-0000-00000000000b', '{}', '{}', null, null, null, 'm1'),
  ('s3', '00000000-0000-0000-0000-00000000000b', '{}', '{}', null, null, null, 'm1'),
  ('s4', '00000000-0000-0000-0000-00000000000b', '{"d1":{}}', '{}', encode(digest('crop'::bytea, 'sha256'), 'hex'), null, null, 'm1'),
  ('sA', '00000000-0000-0000-0000-00000000000a', '{"d1":{}}', '{}', null, null, null, 'm1');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000b","role":"authenticated"}';
select throws_ok($$select register_dog('{"id":"d1","name":"Again","sex":"female","age_band":"adult","ear_notch":"yes"}', '[]')$$,
  '23505', null, 'someone else''s dog id is registered once');
select throws_ok($$select submit_pick('sA', null, '{"shown_count":1,"app_version":"1"}')$$, '42501', null,
  'not someone else''s scan');
select throws_ok($$select submit_pick('s1', 'd1', '{"shown_count":1,"picked_index":0,"top_shown":true,"app_version":"1"}',
  'other'::bytea)$$, '23514', null, 'the crop must be the scanned one');
select throws_ok($$select submit_pick('s3', 'd1', '{"shown_count":1,"picked_index":0,"top_shown":true,"app_version":"1"}',
  'crop'::bytea)$$, '42501', null, 'only a dog that was offered');
select is(submit_pick('s1', 'd1', '{"shown_count":3,"picked_index":0,"top_shown":true,"app_version":"1"}',
  'crop'::bytea, true), 'pending', 'b says yes, it is Moti');
select is((select owner_uid::text || '|' || (pick->>'topDogId') from scan_confirmations where scan_id = 's1'),
  '00000000-0000-0000-0000-00000000000a|d1', 'owner and top dog come from the server');
select throws_ok($$select submit_pick('s1', null, '{"shown_count":1,"app_version":"1"}')$$, '23505', null, 'answered once');
select is(submit_pick('s2', null, '{"shown_count":2,"app_version":"1"}'), 'approved', '"none of these" needs no review');
select is((select count from confirm_quota), 1, 'only the yes counts against the quota');
select lives_ok($$select register_dog('{"id":"d3","name":"New","sex":"male","age_band":"puppy","ear_notch":"no"}',
  '[{"id":"q1"},{"id":"q2"}]')$$,
  'b registers the new dog');
select lives_ok($$select set_new_dog('s2', 'd3')$$, 'and links it to the scan');
reset role; set local request.jwt.claims = '';
update confirm_quota set count = 20;
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000b","role":"authenticated"}';
select lives_ok($$select submit_pick('s3', null, '{"shown_count":1,"app_version":"1"}')$$,
  '"none of these" still works at the quota');
select throws_ok($$select submit_pick('s4', 'd1', '{"shown_count":1,"picked_index":0,"top_shown":true,"app_version":"1"}',
  'crop'::bytea)$$, 'P0429', null, 'twenty answers a day');

-- review
select throws_ok($$select review_confirmation('s1', true)$$, '42501', null, 'only admins review');
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000c","role":"authenticated","app_metadata":{"admin":true}}';
select lives_ok($$select review_confirmation('s1', false)$$, 'an admin rejects');
select is((select status || '|' || (crop is null)::text from scan_confirmations where scan_id = 's1'),
  'rejected|true', 'a rejected answer loses its crop');

select * from finish();
rollback;
