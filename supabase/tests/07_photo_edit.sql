begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(6);

insert into auth.users (id) values ('00000000-0000-0000-0000-00000000000a');
insert into dogs (id, name, sex, age_band, ear_notch, kind, registered_by) values
  ('d1', 'Bruno', 'male', 'adult', 'no', 'street', '00000000-0000-0000-0000-00000000000a');
insert into dog_photos (id, dog_id, type, storage_path) values
  ('p1', 'd1', 'body', 'd1/p1.jpg'), ('p2', 'd1', 'body', 'd1/p2.jpg'),
  ('p3', 'd1', 'face', 'd1/p3.jpg'), ('p4', 'd1', 'body', 'd1/p4.jpg'),
  ('n1', 'd1', 'nose', 'd1/n1.jpg');
insert into storage.objects (bucket_id, name, owner_id, metadata) values
  ('dog-photos', 'd1/p5.jpg', '00000000-0000-0000-0000-00000000000a', '{"mimetype":"image/jpeg","size":1000}'),
  ('dog-photos', 'd1/p6.jpg', '00000000-0000-0000-0000-00000000000a', '{"mimetype":"image/jpeg","size":1000}');
insert into photo_checks (photo_id, dog_id, uid, verdict, score, model_id) values
  ('p5', 'd1', '00000000-0000-0000-0000-00000000000a', 'ok', 0.01, 'm'),
  ('p6', 'd1', '00000000-0000-0000-0000-00000000000a', 'ok', 0.01, 'm');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000a","role":"authenticated"}';

-- the owner can't delete a photo row directly: only the AI service removes one
select throws_ok($$delete from dog_photos where id = 'p1'$$, '42501', null, 'no direct delete, even for the owner');
select is((select count(*)::int from dog_photos where dog_id = 'd1'), 5, 'all photos still there');

-- the fifth gallery photo is allowed (the nose photo doesn't count), the sixth is not
select lives_ok($$select public.add_dog_photo('d1', '{"id":"p5","type":"body"}')$$, 'fifth gallery photo');
select throws_ok($$select public.add_dog_photo('d1', '{"id":"p6","type":"body"}')$$, 'P0429', 'too many photos', 'no sixth');
select is((select count(*)::int from dog_photos where dog_id = 'd1' and type in ('body', 'face')), 5, 'five in the gallery');
select is((select storage_path from dog_photos where id = 'p5'), 'd1/p5.jpg', 'added in the dog''s folder');

select * from finish();
rollback;
