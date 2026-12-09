-- The pack board and the change log the AI service follows (phase 2).
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(20);

insert into auth.users (id) values
  ('00000000-0000-0000-0000-00000000000a'), ('00000000-0000-0000-0000-00000000000b'),
  ('00000000-0000-0000-0000-00000000000c');
insert into profiles (id, display_name) values
  ('00000000-0000-0000-0000-00000000000a', 'Asha'), ('00000000-0000-0000-0000-00000000000b', 'Sunny Neighbour');
insert into dogs (id, name, sex, age_band, ear_notch, kind, registered_by) values
  ('d1', 'Moti', 'female', 'adult', 'yes', 'street', '00000000-0000-0000-0000-00000000000a');

select is(real_name('  Asha   R '), 'Asha R', 'names are trimmed');
select is(real_name('Sunny Neighbour'), null, 'a generated name is no name');
select is(board_record_meet('00000000-0000-0000-0000-00000000000a', 'd1', '00000000-0000-0000-0000-00000000000a'), null,
  'nobody meets their own dog');
select is(board_record_meet('00000000-0000-0000-0000-00000000000b', 'd1', '00000000-0000-0000-0000-00000000000a', 's1'),
  '{"dog_id":"d1","points":15,"first":true}'::jsonb, 'the first meet of a dog is 15');
select is(board_record_meet('00000000-0000-0000-0000-00000000000b', 'd1', '00000000-0000-0000-0000-00000000000a'), null,
  'once per person per dog');
select is(board_record_meet('00000000-0000-0000-0000-00000000000c', 'd1', '00000000-0000-0000-0000-00000000000a')->'points',
  '5'::jsonb, 'later meets are 5');
select is((select points from scores where uid = '00000000-0000-0000-0000-00000000000a'), 6, 'the owner gets 3 a meet');
select is((select name from scores where uid = '00000000-0000-0000-0000-00000000000a'), 'Asha', 'with their name');
select is((select name from scores where uid = '00000000-0000-0000-0000-00000000000b'), null, 'a generated name stays off');
select is(board_record_add('00000000-0000-0000-0000-00000000000a', 'd1'), 10, 'an add is 10');
select is(board_record_add('00000000-0000-0000-0000-00000000000b', 'd1'), null, 'a dog is added once');
update scores set add_day = ist_day(), add_day_count = 20 where uid = '00000000-0000-0000-0000-00000000000a';
insert into dogs (id, name, sex, age_band, ear_notch, registered_by) values
  ('d2', 'Kalu', 'male', 'adult', 'no', '00000000-0000-0000-0000-00000000000a');
select is(board_record_add('00000000-0000-0000-0000-00000000000a', 'd2'), 0, 'past twenty a day an add counts nothing');

select board_offer('00000000-0000-0000-0000-00000000000c', array['d1'], null);
select is(board_find_offer('00000000-0000-0000-0000-00000000000c', 'd1'), '{"scan_id":null}'::jsonb, 'an offer covers its dogs');
select is(board_find_offer('00000000-0000-0000-0000-00000000000c', 'd2'), null, 'and no other');
select is(board_record_dog_scan('00000000-0000-0000-0000-00000000000c', 'd1', 'sC'),
  '{"week_pickers":0,"first_this_week":true}'::jsonb, 'the first picker this week');
select is(board_record_dog_scan('00000000-0000-0000-0000-00000000000c', 'd1', 'sC2'), null, 'once a day');

-- undo of c's pick in scan sC
insert into scan_confirmations (scan_id, dog_id, confirmer_uid, owner_uid, answer, status, scan, pick)
values ('sC', 'd1', '00000000-0000-0000-0000-00000000000c', '00000000-0000-0000-0000-00000000000a',
        'yes', 'pending', '{"score":0.5}', '{"modelId":"m"}');
update meets set scan_id = 'sC' where uid = '00000000-0000-0000-0000-00000000000c';
select is(board_picked('00000000-0000-0000-0000-00000000000c', 'd1', 'sC', 0.6), true, 'a low-score pick is seen');
select is(board_undo_pick('00000000-0000-0000-0000-00000000000c', 'sC'), '{"dog_id":"d1","points":5}'::jsonb,
  'undo takes the meet back');
select is((select scans from dog_scores where dog_id = 'd1'), 0, 'and the dog-board scan');

select ok((select count(*) from change_log where tbl = 'dogs' and id = 'd1') > 0, 'dog changes are logged');

select * from finish();
rollback;
