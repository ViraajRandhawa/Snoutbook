-- Profile photos (20261210000700, sb31 item 5): only the service writes them, anyone may
-- see them, the daily cap, and reports that take one off a profile.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(17);

insert into auth.users (id) values
  ('00000000-0000-0000-0000-00000000000a'), ('00000000-0000-0000-0000-00000000000b'),
  ('00000000-0000-0000-0000-00000000000c'), ('00000000-0000-0000-0000-00000000000d'),
  ('00000000-0000-0000-0000-00000000000e');
-- reporters' accounts are old enough to count (20261211100700, M33)
update auth.users set created_at = now() - interval '30 days';
insert into profiles (id, display_name) values
  ('00000000-0000-0000-0000-00000000000a', 'Asha'), ('00000000-0000-0000-0000-00000000000b', 'Bina');
insert into dogs (id, name, sex, age_band, ear_notch, kind, registered_by) values
  ('d1', 'Moti', 'female', 'adult', 'yes', 'street', '00000000-0000-0000-0000-00000000000a');

-- the service (this role) sets a's photo
select lives_ok($$update profiles set avatar_path =
  '00000000-0000-0000-0000-00000000000a/0123456789abcdef0123456789abcdef.jpg'
  where id = '00000000-0000-0000-0000-00000000000a'$$, 'the service sets a profile photo');
select throws_ok($$update profiles set avatar_path = 'elsewhere/x.jpg'
  where id = '00000000-0000-0000-0000-00000000000b'$$, '23514', null, 'only a path in the avatars shape');
select ok((select public from storage.buckets where id = 'avatars'), 'the avatars bucket is public');
select is(avatar_upload_check('00000000-0000-0000-0000-00000000000a'), null, 'a may upload one');
select is(avatar_upload_check('00000000-0000-0000-0000-00000000000c'), 'no-profile', 'not without a profile');
insert into avatar_checks (uid, verdict, score, model_id)
  select '00000000-0000-0000-0000-00000000000b', 'ok', 0.01, 'm' from generate_series(1, 10);
select is(avatar_upload_check('00000000-0000-0000-0000-00000000000b'), 'daily-cap', 'ten a day');

-- people
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000b","role":"authenticated"}';
select is((select avatar_path from profiles where id = '00000000-0000-0000-0000-00000000000a'),
  '00000000-0000-0000-0000-00000000000a/0123456789abcdef0123456789abcdef.jpg', 'anyone signed in sees it');
select throws_ok($$update profiles set avatar_path = null where id = auth.uid()$$, '42501', null,
  'nobody sets their own path');
select throws_ok($$select * from avatar_checks$$, '42501', null, 'checks are the service''s');
select throws_ok($$select avatar_upload_check(auth.uid())$$, '42501', null, 'so is the check');
select throws_ok($$insert into storage.objects (bucket_id, name) values
  ('avatars', '00000000-0000-0000-0000-00000000000b/0123456789abcdef0123456789abcdef.jpg')$$,
  '42501', null, 'nobody uploads to the bucket directly');
reset role; set local request.jwt.claims = '';
set local role anon;
select is((select avatar_path from profiles where id = '00000000-0000-0000-0000-00000000000a'),
  '00000000-0000-0000-0000-00000000000a/0123456789abcdef0123456789abcdef.jpg',
  'a visitor sees a dog owner''s photo too');
reset role;

-- reports: b, c, d report a's photo, seen on Moti's page; the author is always Moti's owner
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000b","role":"authenticated"}';
select lives_ok($$insert into reports (id, target_type, dog_id, author_id, body_snapshot, reason)
  values ('ra1', 'avatar', 'd1', '00000000-0000-0000-0000-00000000000e', 'x', 'sexual')$$, 'b reports it');
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000c","role":"authenticated"}';
select lives_ok($$insert into reports (id, target_type, dog_id, body_snapshot, reason)
  values ('ra2', 'avatar', 'd1', 'x', 'harassment')$$, 'c reports it');
reset role; set local request.jwt.claims = '';
select results_eq($$select author_id::text || ' ' || body_snapshot from reports where id = 'ra1'$$,
  $$values ('00000000-0000-0000-0000-00000000000a 00000000-0000-0000-0000-00000000000a/0123456789abcdef0123456789abcdef.jpg')$$,
  'the report names the owner and the photo, whatever was sent');
select isnt((select avatar_path from profiles where id = '00000000-0000-0000-0000-00000000000a'), null,
  'two reports leave it up');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000d","role":"authenticated"}';
insert into reports (id, target_type, dog_id, body_snapshot, reason) values ('ra3', 'avatar', 'd1', 'x', 'sexual');
reset role; set local request.jwt.claims = '';
select is((select avatar_path from profiles where id = '00000000-0000-0000-0000-00000000000a'), null,
  'the third takes it off the profile');

select * from finish();
rollback;
