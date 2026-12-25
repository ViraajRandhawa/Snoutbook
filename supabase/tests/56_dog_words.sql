-- 20261225180000: the word filter on what a person writes about a dog.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(18);

insert into auth.users (id) values ('00000000-0000-0000-0000-0000000056a1');
-- two checked photos for each dog a person registers below
insert into storage.objects (bucket_id, name, owner_id, metadata)
  select 'dog-photos', d || '/' || d || p || '.jpg', '00000000-0000-0000-0000-0000000056a1', '{"size": 1000}'
    from unnest(array['w1','w2']) d, unnest(array['a','b']) p;
insert into photo_checks (photo_id, dog_id, uid, verdict, score, model_id)
  select d || p, d, '00000000-0000-0000-0000-0000000056a1', 'ok', 0.01, 'm'
    from unnest(array['w1','w2']) d, unnest(array['a','b']) p;
-- stored before the filter, by berry's own key: allowed
insert into dogs (id, name, status, sex, age_band, ear_notch, kind, registered_by) values
  ('w-old', 'Bastard', 'active', 'male', 'adult', 'no', 'street', '00000000-0000-0000-0000-0000000056a1');
select is((select name from dogs where id = 'w-old'), 'Bastard', 'a write with the service key is not checked');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000056a1","role":"authenticated"}';
select throws_ok($$select register_dog('{"id":"w1","name":"B1tch","sex":"female","age_band":"adult","ear_notch":"no"}', '[{"id":"w1a"},{"id":"w1b"}]')$$,
  '23514', 'words not allowed', 'a slur as a name is refused');
select throws_ok($$select register_dog('{"id":"w1","name":"Moti","sex":"female","age_band":"adult","ear_notch":"no","notes":"owned by a madarchod"}', '[{"id":"w1a"},{"id":"w1b"}]')$$,
  '23514', 'words not allowed', 'and in the notes');
select is((select count(*) from dogs where id = 'w1'), 0::bigint, 'nothing was stored');
select is(register_dog('{"id":"w1","name":"Kutti","sex":"female","age_band":"adult","ear_notch":"no","notes":"Sleeps by the temple. Shy."}', '[{"id":"w1a"},{"id":"w1b"}]'),
  'w1', 'an ordinary name and note pass');
select is(register_dog('{"id":"w2","name":"Kalu","sex":"male","age_band":"adult","ear_notch":"no","area_label":"Bhangi Colony"}', '[{"id":"w2a"},{"id":"w2b"}]'),
  'w2', 'no notes is fine, and a real place passes');

select throws_ok($$update dogs set name = 'Gandu' where id = 'w1'$$, '23514', 'words not allowed', 'an edit is checked');
select throws_ok($$update dogs set notes = 'f u c k' where id = 'w1'$$, '23514', 'words not allowed', 'its notes too');
select throws_ok($$update dogs set area_label = 'Madarchod Lane' where id = 'w1'$$, '23514', 'words not allowed', 'a typed place');
select throws_ok($$update dogs set city = 'Chutiya' where id = 'w1'$$, '23514', 'words not allowed', 'and its city');
select throws_ok($$update dogs set breed_label = 'bitch' where id = 'w1'$$, '23514', 'words not allowed', 'and the breed');
select lives_ok($$update dogs set area_label = 'Chamar Mohalla', city = 'Lund', breed_label = 'indie' where id = 'w1'$$,
  'places that are called that');
select ok(not place_blocked('भंगी कॉलोनी'), 'in Hindi as well');
select ok(not place_blocked(null), 'no place is fine');
select lives_ok($$update dogs set name = 'Laali', notes = null where id = 'w1'$$, 'an ordinary edit passes');
select lives_ok($$update dogs set name = 'Bastard', notes = 'Limps a little' where id = 'w-old'$$,
  'a dog that already has such a name can still be edited');
select is((select notes from dogs where id = 'w-old'), 'Limps a little', 'and the edit is stored');
select throws_ok($$update dogs set name = 'Bitch' where id = 'w-old'$$, '23514', 'words not allowed', 'but not to another one');

select * from finish();
rollback;
