-- 20261225120000: what a deleted account left behind goes with it (privacy policy 13.2).
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(10);

insert into auth.users (id) values
  ('00000000-0000-0000-0000-0000000051a1'),  -- registered the dog, stays
  ('00000000-0000-0000-0000-0000000051b1'),  -- deletes the account
  ('00000000-0000-0000-0000-0000000051c1');  -- stays
insert into dogs (id, name, sex, age_band, ear_notch, kind, approx_geohash, registered_by) values
  ('dog-51-a', 'Kalu', 'male', 'adult', 'no', 'street', 'tdr1v', '00000000-0000-0000-0000-0000000051a1'),
  ('dog-51-b', 'Moti', 'male', 'adult', 'no', 'street', 'tdr1v', '00000000-0000-0000-0000-0000000051b1');

insert into reports (id, target_type, dog_id, comment_id, author_id, body_snapshot, reason, reporter_id, handled_at) values
  ('r51-comment', 'comment', 'dog-51-a', 'c51-1', '00000000-0000-0000-0000-0000000051b1', 'their words', 'spam',
   '00000000-0000-0000-0000-0000000051c1', now()),
  ('r51-dog', 'dog', 'dog-51-b', null, '00000000-0000-0000-0000-0000000051b1', 'Moti, their notes', 'other',
   '00000000-0000-0000-0000-0000000051c1', now()),
  ('r51-open', 'comment', 'dog-51-a', 'c51-2', '00000000-0000-0000-0000-0000000051b1', 'still open', 'spam',
   '00000000-0000-0000-0000-0000000051c1', null),
  ('r51-stays', 'comment', 'dog-51-a', 'c51-3', '00000000-0000-0000-0000-0000000051c1', 'words of someone who stays', 'spam',
   '00000000-0000-0000-0000-0000000051a1', now());
insert into dog_scan_days (dog_id, uid, day, week) values
  ('dog-51-a', '00000000-0000-0000-0000-0000000051b1', '2026-12-25', '2026-W52'),
  ('dog-51-a', '00000000-0000-0000-0000-0000000051c1', '2026-12-25', '2026-W52');
insert into push_limits (key, day) values
  ('nearNew_u_00000000-0000-0000-0000-0000000051b1', '2026-12-25'),
  ('noteReply_dog-51-a_00000000-0000-0000-0000-0000000051b1', '2026-12-25'),
  ('nearNew_u_00000000-0000-0000-0000-0000000051c1', '2026-12-25');

delete from auth.users where id = '00000000-0000-0000-0000-0000000051b1';

select is((select count(*)::int from dog_scan_days where uid = '00000000-0000-0000-0000-0000000051b1'),
  0, 'the deleted account''s dog scans are gone');
select is((select count(*)::int from dog_scan_days where uid = '00000000-0000-0000-0000-0000000051c1'),
  1, 'another account''s dog scan stays');
select is((select count(*)::int from push_limits where key like '%51b1'), 0, 'no push limit names the deleted account');
select is((select count(*)::int from push_limits where key like '%51c1'), 1, 'another account''s push limit stays');

do $$ begin perform job_daily_sweep(); end $$;
select is((select body_snapshot from reports where id = 'r51-comment'), '',
  'a handled report loses the text the deleted account wrote');
select is((select body_snapshot from reports where id = 'r51-dog'), '',
  'and the text of a dog the deleted account registered');
select is((select body_snapshot from reports where id = 'r51-open'), 'still open', 'an open report keeps its text');
select is((select body_snapshot from reports where id = 'r51-stays'), 'words of someone who stays',
  'a handled report about someone who stays keeps its text');

-- A note's push carries the note's id, never its words: they are read when it is sent.
insert into push_devices (token, user_id, platform, comments) values
  ('token-51-a1', '00000000-0000-0000-0000-0000000051a1', 'ios', true);
insert into comments (id, dog_id, body, author_id, author_name) values
  ('c51-new', 'dog-51-a', 'Asleep by the gate', '00000000-0000-0000-0000-0000000051c1', 'Asha');
select is((select payload ->> 'commentId' from push_queue where kind = 'dogNote' and dog_id = 'dog-51-a'), 'c51-new',
  'the queued push names the note');
select is((select count(*)::int from push_queue where payload::text like '%Asleep%'), 0,
  'and holds none of its words');

select * from finish();
rollback;
