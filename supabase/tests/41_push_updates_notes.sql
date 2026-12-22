begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(9);

insert into auth.users (id) values
  ('00000000-0000-0000-0000-0000000000a1'), -- owner
  ('00000000-0000-0000-0000-0000000000b2'), -- commenter 1 (recent)
  ('00000000-0000-0000-0000-0000000000c3'), -- commenter 2 (new note author)
  ('00000000-0000-0000-0000-0000000000d4'), -- old commenter (>30d)
  ('00000000-0000-0000-0000-0000000000e5'); -- blocked by owner

insert into dogs (id, name, sex, age_band, ear_notch, kind, approx_geohash, registered_by) values
  ('dog-m3-1', 'Kalu', 'male', 'adult', 'no', 'street', 'tdr1v', '00000000-0000-0000-0000-0000000000a1');

-- 5-arg save_push_device stores comments and weekly prefs
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}';
select lives_ok(
  $$select public.save_push_device('tok-owner-m3', 'ios', true, true, false)$$,
  '5-arg save_push_device saves prefs'
);
select throws_ok(
  $$select * from public.push_queue$$,
  '42501',
  null,
  'authenticated cannot read push_queue'
);
-- Claims too: left set, the comment trigger makes every comment below a1's.
reset role;
set local request.jwt.claims = '';

select is(
  (select comments::text || '/' || weekly::text from push_devices where token = 'tok-owner-m3'),
  'true/false',
  'comments=true, weekly=false saved'
);

insert into push_devices (token, user_id, platform, comments, weekly) values
  ('tok-b2-m3', '00000000-0000-0000-0000-0000000000b2', 'ios', true, true),
  ('tok-c3-m3', '00000000-0000-0000-0000-0000000000c3', 'ios', true, true),
  ('tok-d4-m3', '00000000-0000-0000-0000-0000000000d4', 'ios', true, true),
  ('tok-e5-m3', '00000000-0000-0000-0000-0000000000e5', 'ios', true, true);

insert into blocks (user_id, blocked_id) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000e5');

-- Prior comments: b2 is within 30 days, d4 is older than 30 days
insert into comments (id, dog_id, body, author_id, author_name, created_at) values
  ('c-old', 'dog-m3-1', 'Old note', '00000000-0000-0000-0000-0000000000d4', 'Old', now() - interval '35 days'),
  ('c-recent', 'dog-m3-1', 'Saw Kalu', '00000000-0000-0000-0000-0000000000b2', 'Rec', now() - interval '2 days');

delete from push_queue;

-- Owner comments on own dog: no dogNote for self, noteReply for b2 only
insert into comments (id, dog_id, body, author_id, author_name) values
  ('c-own', 'dog-m3-1', 'Fed Kalu', '00000000-0000-0000-0000-0000000000a1', 'Owner');
select is(
  (select count(*)::int from push_queue where kind = 'dogNote' and user_id = '00000000-0000-0000-0000-0000000000a1'),
  0,
  'owner does not get dogNote for own comment'
);
select is(
  (select array_agg(user_id::text order by user_id) from push_queue where kind = 'noteReply'),
  array['00000000-0000-0000-0000-0000000000b2'],
  'only recent commenter gets noteReply (not >30d or self)'
);

delete from push_queue;

-- Blocked user comments: owner does not get dogNote
insert into comments (id, dog_id, body, author_id, author_name) values
  ('c-blocked', 'dog-m3-1', 'Blocked note', '00000000-0000-0000-0000-0000000000e5', 'Blk');
select is(
  (select count(*)::int from push_queue where kind = 'dogNote' and user_id = '00000000-0000-0000-0000-0000000000a1'),
  0,
  'owner does not get dogNote from blocked user'
);

delete from push_queue;

-- c3 comments: owner gets dogNote with snippet, b2 gets noteReply without owner duplicate
insert into comments (id, dog_id, body, author_id, author_name) values
  ('c-new', 'dog-m3-1', 'Fed and asleep outside the metro gate.', '00000000-0000-0000-0000-0000000000c3', 'New');
select is(
  (select payload->>'dogName' || '|' || (payload->>'snippet')
     from push_queue
    where kind = 'dogNote' and user_id = '00000000-0000-0000-0000-0000000000a1'),
  'Kalu|Fed and asleep outside the metro gate.',
  'dogNote payload has dogName and snippet'
);
select is(
  (select count(*)::int from push_queue where kind = 'noteReply' and user_id = '00000000-0000-0000-0000-0000000000a1'),
  0,
  'owner does not also get noteReply'
);
select is(
  (select array_agg(user_id::text order by user_id) from push_queue where kind = 'noteReply'),
  -- e5 too: blocked by the owner, not by this note's author.
  array['00000000-0000-0000-0000-0000000000b2', '00000000-0000-0000-0000-0000000000e5'],
  'recent commenters get noteReply on new note'
);

select * from finish();
rollback;
