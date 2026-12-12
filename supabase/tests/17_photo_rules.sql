-- H14, L26, L27: the photo counts and the key photo.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(9);

insert into auth.users (id) values ('00000000-0000-0000-0000-0000000000f1');
insert into dogs (id, name, sex, age_band, ear_notch, kind, registered_by) values
  ('dF', 'Bruno', 'male', 'adult', 'no', 'street', '00000000-0000-0000-0000-0000000000f1'),
  ('dG', 'Kalu', 'male', 'adult', 'no', 'street', '00000000-0000-0000-0000-0000000000f1');
insert into dog_photos (id, dog_id, type, storage_path) values
  ('f1', 'dF', 'body', 'dF/f1.jpg'), ('f2', 'dF', 'body', 'dF/f2.jpg'), ('f3', 'dF', 'body', 'dF/f3.jpg'),
  ('f4', 'dF', 'body', 'dF/f4.jpg'), ('f5', 'dF', 'body', 'dF/f5.jpg'), ('g1', 'dG', 'body', 'dG/g1.jpg');
insert into photo_holds (photo_id, dog_id, reason) values ('f5', 'dF', 'filter');
insert into storage.objects (bucket_id, name, owner_id, metadata)
  select 'dog-photos', 'dF/' || i || '.jpg', null, '{"size": 1000}'
    from unnest(array['a1','a2','a3','a4','a5','a6','n1']) i;
insert into storage.objects (bucket_id, name, owner_id, metadata) values
  ('dog-photos', 'dN/r1.jpg', null, '{"size": 1000}'), ('dog-photos', 'dN/r2.jpg', null, '{"size": 1000}'),
  ('dog-photos', 'dN/r3.jpg', null, '{"size": 1000}'), ('dog-photos', 'dN/r4.jpg', null, '{"size": 1000}'),
  ('dog-photos', 'dN/r5.jpg', null, '{"size": 1000}'), ('dog-photos', 'dN/r6.jpg', null, '{"size": 1000}');
insert into photo_checks (photo_id, dog_id, uid, verdict, score, model_id)
  select i, 'dF', '00000000-0000-0000-0000-0000000000f1', 'ok', 0.01, 'm'
    from unnest(array['a1','a2','a3','a4','a5','a6','n1']) i;
insert into photo_checks (photo_id, dog_id, uid, verdict, score, model_id)
  select i, 'dN', '00000000-0000-0000-0000-0000000000f1', 'ok', 0.01, 'm'
    from unnest(array['r1','r2','r3','r4','r5','r6']) i;

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000f1","role":"authenticated"}';
select lives_ok($$select add_dog_photo('dF', '{"id":"a1"}')$$, 'a held photo leaves room for a fifth (H14)');
select throws_ok($$select add_dog_photo('dF', '{"id":"a2"}')$$, 'P0429', 'too many photos', 'five shown is the cap');
select throws_ok($$select add_dog_photo('dF', '{"id":"n1","type":"nose"}')$$, '23514', null,
  'no nose photos past the cap (L26)');
select throws_ok($$select register_dog('{"id":"dN","name":"Moti","sex":"female","age_band":"adult","ear_notch":"yes"}',
  '[{"id":"r1"}]')$$, '23514', null, 'one photo is too few (L26)');
select throws_ok($$select register_dog('{"id":"dN","name":"Moti","sex":"female","age_band":"adult","ear_notch":"yes"}',
  '[{"id":"r1"},{"id":"r2"},{"id":"r3"},{"id":"r4"},{"id":"r5"},{"id":"r6"}]')$$, '23514', null, 'six are too many');
select is(register_dog('{"id":"dN","name":"Moti","sex":"female","age_band":"adult","ear_notch":"yes"}',
  '[{"id":"r1"},{"id":"r2"}]'), 'dN', 'two will do');
select throws_ok($$update dogs set primary_photo_id = 'g1' where id = 'dF'$$, '23503', null,
  'another dog''s photo cannot be the key photo (L27)');
select lives_ok($$update dogs set primary_photo_id = 'f2' where id = 'dF'$$, 'one of its own can');

reset role;
-- four shown and six held: no more at all
delete from dog_photos where id = 'a1';
insert into dog_photos (id, dog_id, type, storage_path)
  select 'h' || i, 'dF', 'body', 'dF/h' || i || '.jpg' from generate_series(1, 5) i;
insert into photo_holds (photo_id, dog_id, reason) select 'h' || i, 'dF', 'filter' from generate_series(1, 5) i;
set local role authenticated;
select throws_ok($$select add_dog_photo('dF', '{"id":"a3"}')$$, 'P0429', 'too many photos waiting for review',
  'ten in all is the end');

select * from finish();
rollback;
