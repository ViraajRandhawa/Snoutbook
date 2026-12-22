-- sb43: submit_pick stores every "yes" as pending until an admin looks at it, so the
-- weekly jobs must count pending scans too, and only leave out rejected ones.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(4);

insert into auth.users (id) values
  ('00000000-0000-0000-0000-0000000044a1'),
  ('00000000-0000-0000-0000-0000000044b2'),
  ('00000000-0000-0000-0000-0000000044c3');
insert into push_devices (token, user_id, platform, weekly) values
  ('tok-44-a', '00000000-0000-0000-0000-0000000044a1', 'ios', true),
  ('tok-44-b', '00000000-0000-0000-0000-0000000044b2', 'ios', true);
insert into dogs (id, name, sex, age_band, ear_notch, kind, approx_geohash, registered_by, status, created_at) values
  ('dog-44-a', 'Biscuit', 'male', 'adult', 'no', 'street', 'tdr1v', '00000000-0000-0000-0000-0000000044a1', 'active', now() - interval '20 days'),
  ('dog-44-b', 'Milo', 'male', 'adult', 'no', 'street', 'tdr1v', '00000000-0000-0000-0000-0000000044b2', 'active', now() - interval '20 days'),
  ('dog-44-c', 'Rani', 'female', 'adult', 'no', 'street', 'tdr1v', '00000000-0000-0000-0000-0000000044a1', 'active', now() - interval '20 days');
-- Yesterday: Biscuit was scanned twice (not reviewed yet), Milo's scan was rejected, and
-- Rani was scanned and then archived.
insert into scan_confirmations (scan_id, dog_id, confirmer_uid, owner_uid, answer, status, scan, created_at) values
  ('scan-44-a', 'dog-44-a', '00000000-0000-0000-0000-0000000044c3', '00000000-0000-0000-0000-0000000044a1', 'yes', 'pending', '{}', now() - interval '1 day'),
  ('scan-44-a2', 'dog-44-a', '00000000-0000-0000-0000-0000000044b2', '00000000-0000-0000-0000-0000000044a1', 'yes', 'pending', '{}', now() - interval '1 day'),
  ('scan-44-c', 'dog-44-c', '00000000-0000-0000-0000-0000000044c3', '00000000-0000-0000-0000-0000000044a1', 'yes', 'pending', '{}', now() - interval '1 day'),
  ('scan-44-b', 'dog-44-b', '00000000-0000-0000-0000-0000000044c3', '00000000-0000-0000-0000-0000000044b2', 'yes', 'rejected', '{}', now() - interval '1 day');
update dogs set archived_at = now() where id = 'dog-44-c';

select is(public.job_weekly_checkins(), 1, 'one check-in');
select is((select dog_id from push_queue where kind = 'checkIn'), 'dog-44-b',
  'a dog scanned yesterday is not "not seen", even before review; a rejected scan does not count');
select is(public.job_monday_recap(), 1, 'one recap');
select is(
  (select user_id::text || '/' || (payload->>'spotted') from push_queue where kind = 'weeklyRecap'),
  '00000000-0000-0000-0000-0000000044a1/1', 'the recap counts Biscuit once: not each scan, nor a rejected one, nor an archived dog');

select * from finish();
rollback;
