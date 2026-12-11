-- H20 / M3: the comment's name is the author's profile name, never the client's.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(3);

insert into auth.users (id) values
  ('00000000-0000-0000-0000-0000000000c1'), ('00000000-0000-0000-0000-0000000000c2');
insert into profiles (id, display_name) values ('00000000-0000-0000-0000-0000000000c1', 'Meera');
insert into dogs (id, name, sex, age_band, ear_notch, kind, approx_geohash, registered_by) values
  ('dogC', 'Kalu', 'male', 'adult', 'no', 'street', 'tdr1v', '00000000-0000-0000-0000-0000000000c1');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000c2","role":"authenticated"}';
insert into comments (id, dog_id, body, author_name) values ('k1', 'dogC', 'hello', 'Meera');
select is((select author_name from comments where id = 'k1'), 'a neighbor',
  'a person without a name cannot borrow someone else''s');
insert into comments (id, dog_id, body, author_name) values ('k2', 'dogC', 'hi', '');
select is((select count(*) from comments where id = 'k2'), 1::bigint, 'and can still comment (M3)');

set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000c1","role":"authenticated"}';
insert into comments (id, dog_id, body, author_name) values ('k3', 'dogC', 'mine', 'Snoutbook');
select is((select author_name from comments where id = 'k3'), 'Meera', 'the name comes from the profile');

select * from finish();
rollback;
