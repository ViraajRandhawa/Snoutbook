-- 20261225130000: a dog's place check (the clue that lost a conflict) has its own table.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(16);

insert into auth.users (id) values
  ('00000000-0000-0000-0000-0000000052a1'), ('00000000-0000-0000-0000-0000000052b1');
insert into storage.objects (bucket_id, name, owner_id, metadata) values
  ('dog-photos', 'dog-52/p52a.jpg', null, '{"size": 1000}'),
  ('dog-photos', 'dog-52/p52b.jpg', null, '{"size": 1000}');
insert into photo_checks (photo_id, dog_id, uid, verdict, score, model_id) values
  ('p52a', 'dog-52', '00000000-0000-0000-0000-0000000052a1', 'ok', 0.01, 'm'),
  ('p52b', 'dog-52', '00000000-0000-0000-0000-0000000052a1', 'ok', 0.01, 'm');

-- registering, as every build of the app does it
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000052a1","role":"authenticated"}';
select is(register_dog('{"id":"dog-52","name":"Moti","sex":"female","age_band":"adult","ear_notch":"yes",
  "kind":"street","approx_geohash":"tdr1v","place_source":"photo","place_confidence":"high",
  "place_evidence":{"source":"typed","geohash":"tdr1y"}}', '[{"id":"p52a"},{"id":"p52b"}]'), 'dog-52', 'a dog is registered');
reset role; set local request.jwt.claims = '';
select is((select place_evidence from dogs where id = 'dog-52'), null, 'the dog''s row is without its place check');
select is((select evidence from dog_place_checks where dog_id = 'dog-52'),
  '{"source":"typed","geohash":"tdr1y"}'::jsonb, 'which is in its own table');
select lives_ok('set constraints all immediate', 'and belongs to the dog');

set local role anon;
select lives_ok($$select * from dogs where id = 'dog-52'$$, 'a build that reads every column of dogs still can');
select throws_ok('select * from dog_place_checks', '42501', null, 'signed out: not the checks');
reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000052b1","role":"authenticated"}';
select throws_ok('select * from dog_place_checks', '42501', null, 'signed in: not the checks');
update dogs set place_evidence = '{"source":"typed","geohash":"tdr1z"}' where id = 'dog-52';

-- the registrant edits the dog, then fixes its place
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000052a1","role":"authenticated"}';
update dogs set name = 'Moti B' where id = 'dog-52';
reset role; set local request.jwt.claims = '';
select is((select evidence ->> 'geohash' from dog_place_checks where dog_id = 'dog-52'), 'tdr1y',
  'someone else''s edit and an edit of the name leave it as it was');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000052a1","role":"authenticated"}';
update dogs set approx_geohash = 'tdr1w', place_evidence = null where id = 'dog-52';
reset role; set local request.jwt.claims = '';
select is((select count(*)::int from dog_place_checks where dog_id = 'dog-52'), 0, 'a new place without one removes it');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000052a1","role":"authenticated"}';
update dogs set approx_geohash = 'tdr1x', place_evidence = '{"source":"photo","geohash":"tdr1y"}' where id = 'dog-52';
select throws_ok($$update dogs set place_evidence = '{"source":"photo","geohash":"tdr1y9"}' where id = 'dog-52'$$,
  '23514', null, 'a finer cell is still refused');
reset role; set local request.jwt.claims = '';
select is((select evidence ->> 'source' from dog_place_checks where dog_id = 'dog-52'), 'photo',
  'a new place with one keeps the new one');
select is((select place_evidence from dogs where id = 'dog-52'), null, 'again not on the dog''s row');

update dogs set approx_geohash = 'tdr1v' where id = 'dog-52';
select is((select count(*)::int from dog_place_checks where dog_id = 'dog-52'), 0, 'a new place that says nothing removes it');

-- a held delete empties the dog's row; a full one takes the check along
update dogs set place_evidence = '{"source":"photo","geohash":"tdr1y"}' where id = 'dog-52';
select is((select count(*)::int from dog_place_checks where dog_id = 'dog-52'), 1, 'the service can write one');
update dogs set status = 'deleted', place_evidence = null where id = 'dog-52';
select is((select count(*)::int from dog_place_checks where dog_id = 'dog-52'), 0, 'gone when a deleted dog''s row is emptied');
update dogs set place_evidence = '{"source":"photo","geohash":"tdr1y"}' where id = 'dog-52';
delete from dogs where id = 'dog-52';
select is((select count(*)::int from dog_place_checks where dog_id = 'dog-52'), 0, 'gone with the dog');

select * from finish();
rollback;
