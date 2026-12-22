-- The Monday recap tells people what others did, never about their own scan or new dog.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(3);

insert into auth.users (id) values
  ('00000000-0000-0000-0000-0000000045a1'),
  ('00000000-0000-0000-0000-0000000045b2'),
  ('00000000-0000-0000-0000-0000000045c3');
insert into push_devices (token, user_id, platform, weekly) values
  ('tok-45-a', '00000000-0000-0000-0000-0000000045a1', 'ios', true),
  ('tok-45-b', '00000000-0000-0000-0000-0000000045b2', 'ios', true);
insert into dogs (id, name, sex, age_band, ear_notch, kind, approx_geohash, registered_by, status, created_at) values
  ('dog-45-a', 'Biscuit', 'male', 'adult', 'no', 'street', 'tdr1v', '00000000-0000-0000-0000-0000000045a1', 'active', now() - interval '20 days'),
  ('dog-45-b', 'Milo', 'male', 'adult', 'no', 'street', 'tdr1v', '00000000-0000-0000-0000-0000000045b2', 'active', now() - interval '20 days');
-- A scanned only their own dog themselves. B's dog was scanned by B and by someone else.
insert into scan_confirmations (scan_id, dog_id, confirmer_uid, owner_uid, answer, status, scan, created_at) values
  ('scan-45-a', 'dog-45-a', '00000000-0000-0000-0000-0000000045a1', '00000000-0000-0000-0000-0000000045a1', 'yes', 'pending', '{}', now() - interval '1 day'),
  ('scan-45-b', 'dog-45-b', '00000000-0000-0000-0000-0000000045b2', '00000000-0000-0000-0000-0000000045b2', 'yes', 'pending', '{}', now() - interval '1 day'),
  ('scan-45-c', 'dog-45-b', '00000000-0000-0000-0000-0000000045c3', '00000000-0000-0000-0000-0000000045b2', 'yes', 'pending', '{}', now() - interval '1 day');
-- A also added a dog this week, in the area both of them follow.
insert into dogs (id, name, sex, age_band, ear_notch, kind, approx_geohash, registered_by, status, created_at) values
  ('dog-45-n', 'Rani', 'female', 'adult', 'no', 'street', 'tdr1v', '00000000-0000-0000-0000-0000000045a1', 'active', now() - interval '1 day');
insert into map_pins (dog_id, cell) values ('dog-45-n', 'tdr1v9xy');
insert into push_cells (token, kind, cell) values
  ('tok-45-a', 'nearNew', 'tdr1v'), ('tok-45-b', 'nearNew', 'tdr1v');

select is(public.job_monday_recap(), 1, 'one recap: nothing to tell someone who only scanned and added their own dogs');
select is((select user_id::text || '/' || (payload->>'spotted') from push_queue where kind = 'weeklyRecap'),
  '00000000-0000-0000-0000-0000000045b2/1', 'a scan by someone else counts, their own does not');
select is((select payload->>'added' from push_queue where kind = 'weeklyRecap'), '1',
  'a neighbour''s new dog counts');

select * from finish();
rollback;
