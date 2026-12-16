-- Display names get the comment filter (Duet L14, 20261215190100, sb39): name_blocked
-- refuses what ai-service/app/admin/name_filter.py refuses (the cases of
-- ai-service/tests/test_name_filter.py; single letters join only when the name is all
-- initials), lets real names through (initials beside a word, the Chutia surname), and the profile trigger treats a
-- hit like a reserved name, checking only a new or changed name.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(39);

select ok(name_blocked(n), 'blocked: ' || n) from unnest(array[
  'Bitch', 'b1tch', 'Fuuuuck', 'motherfucker', 'Chutiya', 'Chutiapa', 'bhosdiwala', 'हरामी',
  'लौड़ा', 'kill yourself', 'kys', 'Spic dog', 'Raj the B@stard', 'F4ggot',
  'f u c k', 'K Y S']) n;
select ok(not name_blocked(n), 'allowed: ' || coalesce(n, 'null')) from unnest(array[
  'Bruno', 'Kaalu', 'Sheru', 'Moti', 'Scunthorpe', 'Ladoo', 'Raja Babu', 'भूरा', '',
  'Randi Sharma', 'Deepa Widanage', 'ਹਰਪ੍ਰੀਤ ਕੌਰ', 'Asha', null,
  'K Y Singh', 'K.Y.S. Rao', 'Chutia', 'Pranab Chutia']) n;

select ok(display_name_reserved('Spic dog'), 'display_name_reserved includes the filter');

insert into auth.users (id) values
  ('00000000-0000-0000-0000-0000000002a1'), ('00000000-0000-0000-0000-0000000002a2'),
  ('00000000-0000-0000-0000-0000000002a3');
-- A name stored before this filter existed.
alter table profiles disable trigger profiles_name;
insert into profiles (id, display_name) values ('00000000-0000-0000-0000-0000000002a3', 'Chutiya Bhai');
alter table profiles enable trigger profiles_name;
select lives_ok($$update profiles set avatar_path = '00000000-0000-0000-0000-0000000002a3/'
  || md5('a') || '.jpg' where id = '00000000-0000-0000-0000-0000000002a3'$$,
  'an avatar write on a row with an old blocked name still succeeds');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000002a3","role":"authenticated"}';
select lives_ok($$update profiles set display_name = 'Chutiya Bhai' where id = auth.uid()$$,
  'saving the same old name again still succeeds (the filter runs only on a change)');
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000002a1","role":"authenticated"}';
insert into profiles (id, display_name) values (auth.uid(), 'Chutiya');
select is((select display_name from profiles where id = auth.uid()), null,
  'a blocked sign-in name is stored as null, never an error');
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000002a2","role":"authenticated"}';
insert into profiles (id, display_name) values (auth.uid(), 'Asha');
select throws_ok($$update profiles set display_name = 'Asha the b1tch' where id = auth.uid()$$,
  '23514', 'name is reserved', 'a blocked rename is refused as reserved');
reset role;

select * from finish();
rollback;
