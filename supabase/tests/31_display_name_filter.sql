-- Display names get the comment filter (Duet L14, 20261215190100, sb39): name_blocked
-- refuses what ai-service/app/admin/name_filter.py refuses (the same cases as
-- ai-service/tests/test_name_filter.py), lets ordinary names through, and the profile
-- trigger treats a hit like a reserved name.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(31);

select ok(name_blocked(n), 'blocked: ' || n) from unnest(array[
  'Bitch', 'b1tch', 'f u c k', 'Fuuuuck', 'motherfucker', 'Chutiya', 'bhosdiwala', 'हरामी',
  'लौड़ा', 'kill yourself', 'k y s', 'Spic dog', 'Raj the B@stard', 'F4ggot']) n;
select ok(not name_blocked(n), 'allowed: ' || coalesce(n, 'null')) from unnest(array[
  'Bruno', 'Kaalu', 'Sheru', 'Moti', 'Scunthorpe', 'Ladoo', 'Raja Babu', 'भूरा', '',
  'Randi Sharma', 'Deepa Widanage', 'ਹਰਪ੍ਰੀਤ ਕੌਰ', 'Asha', null]) n;

select ok(display_name_reserved('Spic dog'), 'display_name_reserved includes the filter');

insert into auth.users (id) values
  ('00000000-0000-0000-0000-0000000002a1'), ('00000000-0000-0000-0000-0000000002a2');
set local role authenticated;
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
