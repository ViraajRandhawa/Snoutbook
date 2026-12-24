-- The Monday recap, worked out for everyone at once: who counts, and which area is named.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(5);

insert into auth.users (id) values
  ('00000000-0000-0000-0000-0000000047a1'), ('00000000-0000-0000-0000-0000000047b2'),
  ('00000000-0000-0000-0000-0000000047c3'), ('00000000-0000-0000-0000-0000000047d4');
insert into push_devices (token, user_id, platform, weekly) values
  ('tok-47-a', '00000000-0000-0000-0000-0000000047a1', 'ios', true),
  ('tok-47-a2', '00000000-0000-0000-0000-0000000047a1', 'ios', true),
  ('tok-47-b', '00000000-0000-0000-0000-0000000047b2', 'ios', true),
  ('tok-47-d', '00000000-0000-0000-0000-0000000047d4', 'ios', false);
insert into push_cells (token, kind, cell) values
  ('tok-47-a', 'nearNew', 'tdr1v'), ('tok-47-a', 'nearSeen', 'tdr1v'), ('tok-47-a2', 'nearNew', 'tdr1v'),
  ('tok-47-a', 'nearNew', 'tdr1w'), ('tok-47-b', 'nearNew', 'tdr1w'), ('tok-47-d', 'nearNew', 'tdr1v');
insert into dogs (id, name, sex, age_band, ear_notch, kind, registered_by, status, created_at, area_label) values
  ('dog-47-1', 'Biscuit', 'male', 'adult', 'no', 'street', '00000000-0000-0000-0000-0000000047a1', 'active', now() - interval '30 days', 'Older'),
  ('dog-47-2', 'Milo', 'male', 'adult', 'no', 'street', '00000000-0000-0000-0000-0000000047c3', 'active', now() - interval '20 days', ' Newer '),
  ('dog-47-3', 'Kali', 'female', 'adult', 'no', 'street', '00000000-0000-0000-0000-0000000047c3', 'active', now() - interval '10 days', '  ');
insert into map_pins (dog_id, cell) values
  ('dog-47-1', 'tdr1v9xy'), ('dog-47-2', 'tdr1w9xy'), ('dog-47-3', 'tdr1w9xz');
insert into scan_confirmations (scan_id, dog_id, confirmer_uid, owner_uid, answer, status, scan, created_at) values
  -- A's own dog, in A's own area, scanned by two others: one dog.
  ('scan-47-1', 'dog-47-1', '00000000-0000-0000-0000-0000000047b2', '00000000-0000-0000-0000-0000000047a1', 'yes', 'pending', '{}', now() - interval '1 day'),
  ('scan-47-2', 'dog-47-1', '00000000-0000-0000-0000-0000000047c3', '00000000-0000-0000-0000-0000000047a1', 'yes', 'pending', '{}', now() - interval '1 day'),
  -- Scanned by A and by B: it counts for both.
  ('scan-47-3', 'dog-47-2', '00000000-0000-0000-0000-0000000047a1', '00000000-0000-0000-0000-0000000047c3', 'yes', 'pending', '{}', now() - interval '1 day'),
  ('scan-47-4', 'dog-47-2', '00000000-0000-0000-0000-0000000047b2', '00000000-0000-0000-0000-0000000047c3', 'yes', 'pending', '{}', now() - interval '1 day'),
  -- Scanned only by B: not B's news.
  ('scan-47-5', 'dog-47-3', '00000000-0000-0000-0000-0000000047b2', '00000000-0000-0000-0000-0000000047c3', 'yes', 'pending', '{}', now() - interval '1 day');

select is(public.job_monday_recap(), 2, 'A and B, not D who turned it off');
select is((select payload from push_queue where kind = 'weeklyRecap' and user_id = '00000000-0000-0000-0000-0000000047a1'),
  '{"spotted": 3, "added": 0, "area": "Newer"}'::jsonb, 'each dog once, and the newest dog with an area name');
select is((select payload from push_queue where kind = 'weeklyRecap' and user_id = '00000000-0000-0000-0000-0000000047b2'),
  '{"spotted": 1, "added": 0, "area": "Newer"}'::jsonb, 'a dog only they scanned is not their news');
select is(public.job_monday_recap(), 0, 'once a week');
select ok(not has_function_privilege('authenticated', 'public.job_monday_recap()', 'execute'), 'not for clients');

select * from finish();
rollback;
