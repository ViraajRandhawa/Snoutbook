-- Attaching a photo (20261210000550, sb31): the AI service stores the bytes with the
-- service key (owner_id NULL), its photo_checks row says who sent them. An object an
-- older build wrote itself counts only while clients may still write to Storage.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(10);

insert into auth.users (id) values
  ('00000000-0000-0000-0000-00000000000a'), ('00000000-0000-0000-0000-00000000000b');
insert into dogs (id, name, sex, age_band, ear_notch, kind, registered_by) values
  ('d1', 'Bruno', 'male', 'adult', 'no', 'street', '00000000-0000-0000-0000-00000000000a');
insert into storage.objects (bucket_id, name, owner_id, metadata) values
  ('dog-photos', 'd1/mine.jpg', null, '{"size": 1000}'),       -- a's, via the service
  ('dog-photos', 'd1/theirs.jpg', null, '{"size": 1000}'),     -- b's, via the service
  ('dog-photos', 'd1/bown.jpg', '00000000-0000-0000-0000-00000000000b', '{"size": 1000}'),
  ('dog-photos', 'd1/old.jpg', '00000000-0000-0000-0000-00000000000a', '{"size": 1000}'),
  ('dog-photos', 'd1/refused.jpg', '00000000-0000-0000-0000-00000000000a', '{"size": 1000}');
insert into photo_checks (photo_id, dog_id, uid, verdict, score, model_id) values
  ('mine', 'd1', '00000000-0000-0000-0000-00000000000a', 'ok', 0.01, 'm'),
  ('theirs', 'd1', '00000000-0000-0000-0000-00000000000b', 'ok', 0.01, 'm'),
  ('gone', 'd1', '00000000-0000-0000-0000-00000000000a', 'ok', 0.01, 'm'),   -- no object
  ('refused', 'd1', '00000000-0000-0000-0000-00000000000a', 'rejected', 0.97, 'm');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000a","role":"authenticated"}';

select lives_ok($$select add_dog_photo('d1', '{"id":"mine"}')$$,
  'the caller''s own photo, stored by the service, attaches');
select is((select uploaded_by::text from dog_photos where id = 'mine'),
  '00000000-0000-0000-0000-00000000000a', 'and is recorded as theirs');
select throws_ok($$select add_dog_photo('d1', '{"id":"theirs"}')$$, '23503', null,
  'someone else''s photo stored by the service does not');
select throws_ok($$select add_dog_photo('d1', '{"id":"bown"}')$$, '23503', null,
  'nor an object someone else wrote');
select throws_ok($$select add_dog_photo('d1', '{"id":"gone"}')$$, '23503', null,
  'a checked photo whose object is missing does not');
select throws_ok($$select add_dog_photo('d1', '{"id":"nothing"}')$$, '23503', null,
  'a photo nobody uploaded does not');
-- After part 2 (..._000600) clients can't write to Storage: their own objects no longer count.
select throws_ok($$select add_dog_photo('d1', '{"id":"old"}')$$, '23503', null,
  'with no client Storage insert, an object the caller wrote itself does not');

-- Before part 2, an older build still writes the object itself.
reset role; set local request.jwt.claims = '';
create policy dog_photos_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'dog-photos' and public.photo_upload_allowed(name));
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000a","role":"authenticated"}';
select lives_ok($$select add_dog_photo('d1', '{"id":"old"}')$$,
  'before part 2, an object an older build wrote with its own JWT attaches');
select throws_ok($$select add_dog_photo('d1', '{"id":"refused"}')$$, 'P0452', null,
  'but not one the filter refused, and it says so');
select throws_ok($$select add_dog_photo('d1', '{"id":"bown"}')$$, '23503', null,
  'nor someone else''s');

select * from finish();
rollback;
