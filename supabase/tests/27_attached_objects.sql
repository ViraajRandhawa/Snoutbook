-- L34: a photo the dog page uses can't be deleted from storage by a client; strays can.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(3);

insert into auth.users (id) values ('00000000-0000-0000-0000-0000000000d1');
insert into dogs (id, name, sex, age_band, ear_notch, registered_by) values
  ('dA', 'Moti', 'female', 'adult', 'yes', '00000000-0000-0000-0000-0000000000d1');
insert into storage.objects (bucket_id, name, owner_id, metadata) values
  ('dog-photos', 'dA/kept.jpg', '00000000-0000-0000-0000-0000000000d1', '{"size": 1000}'),
  ('dog-photos', 'dA/stray.jpg', '00000000-0000-0000-0000-0000000000d1', '{"size": 1000}');
insert into dog_photos (id, dog_id, type, storage_path) values ('kept', 'dA', 'body', 'dA/kept.jpg');

set local storage.allow_delete_query = 'true';
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000d1","role":"authenticated"}';
delete from storage.objects where bucket_id = 'dog-photos' and name like 'dA/%';
reset role; set local request.jwt.claims = '';

select is((select count(*)::int from storage.objects where name = 'dA/kept.jpg'), 1, 'the attached photo stays');
select is((select count(*)::int from storage.objects where name = 'dA/stray.jpg'), 0, 'the owner''s stray goes');
select ok(not has_function_privilege('anon', 'public.photo_attached(text)', 'execute'), 'anon can''t ask');

select * from finish();
rollback;
