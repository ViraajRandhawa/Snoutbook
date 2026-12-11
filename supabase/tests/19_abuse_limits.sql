-- M33 new accounts don't hide photos; M34 report fields come from the database;
-- M38 no client scans, blocks capped.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(9);

insert into auth.users (id, created_at) values
  ('00000000-0000-0000-0000-0000000000a7', now() - interval '30 days'),
  ('00000000-0000-0000-0000-0000000000b7', now()), ('00000000-0000-0000-0000-0000000000c7', now()),
  ('00000000-0000-0000-0000-0000000000d7', now());
insert into dogs (id, name, sex, age_band, ear_notch, kind, notes, registered_by) values
  ('dA', 'Moti', 'female', 'adult', 'yes', 'street', 'by the tea stall', '00000000-0000-0000-0000-0000000000a7');
insert into dog_photos (id, dog_id, type, storage_path) values ('pA', 'dA', 'body', 'dA/pA.jpg');
insert into comments (id, dog_id, body, author_id, author_name) values
  ('cA', 'dA', 'she is lovely', '00000000-0000-0000-0000-0000000000a7', 'Asha');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000b7","role":"authenticated"}';
insert into reports (id, target_type, dog_id, photo_id, body_snapshot, reason) values ('x1', 'photo', 'dA', 'pA', 'x', 'sexual');
select lives_ok($$insert into reports (id, target_type, dog_id, comment_id, author_id, body_snapshot, reason)
  values ('x9', 'comment', 'dA', 'cA', '00000000-0000-0000-0000-0000000000d7', 'made up', 'spam')$$, 'a comment report');
select throws_ok($$insert into reports (id, target_type, dog_id, comment_id, body_snapshot, reason)
  values ('x8', 'comment', 'dA', 'nope', 'x', 'spam')$$, '23503', null, 'names a comment on that dog');
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000c7","role":"authenticated"}';
insert into reports (id, target_type, dog_id, photo_id, body_snapshot, reason) values ('x2', 'photo', 'dA', 'pA', 'x', 'sexual');
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000d7","role":"authenticated"}';
insert into reports (id, target_type, dog_id, photo_id, body_snapshot, reason) values ('x3', 'photo', 'dA', 'pA', 'x', 'sexual');
select throws_ok($$insert into scans (id, outcome) values ('s1', 'no_match')$$, '42501', null,
  'clients don''t write scans (M38)');
select throws_ok($$insert into blocks (blocked_id) values ('00000000-0000-0000-0000-0000000000d7')$$, '23514', null,
  'nobody blocks themselves');

reset role; set local request.jwt.claims = '';
select is((select count(*)::int from photo_holds where photo_id = 'pA'), 0,
  'three brand-new accounts don''t hide a photo (M33)');
select results_eq($$select author_id::text || '|' || body_snapshot from reports where id = 'x9'$$,
  $$values ('00000000-0000-0000-0000-0000000000a7|she is lovely')$$, 'the comment''s real author and text (M34)');
select is((select body_snapshot from reports where id = 'x1'), e'Moti\nby the tea stall', 'the dog''s own text');
insert into blocks (user_id, blocked_id)
  select '00000000-0000-0000-0000-0000000000b7', gen_random_uuid() from generate_series(1, 50);

-- an established account's report now makes three that count? b, c, d are still new.
update auth.users set created_at = now() - interval '30 days';
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000b7","role":"authenticated"}';
select throws_ok($$insert into blocks (blocked_id) values ('00000000-0000-0000-0000-0000000000c7')$$, 'P0429', null,
  '50 blocks a day');
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000c7","role":"authenticated"}';
insert into reports (id, target_type, dog_id, photo_id, body_snapshot, reason) values ('x4', 'photo', 'dA', 'pA', 'x', 'other');
reset role; set local request.jwt.claims = '';
select is((select reason from photo_holds where photo_id = 'pA'), 'reports',
  'once the reporters are established, three of them do');

select * from finish();
rollback;
