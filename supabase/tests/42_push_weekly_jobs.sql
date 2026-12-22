begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(6);

insert into auth.users (id) values
  ('00000000-0000-0000-0000-0000000000f1'), -- quiet dog owner, active cell
  ('00000000-0000-0000-0000-0000000000f2'); -- empty cell user, recent dog

insert into push_devices (token, user_id, platform, weekly) values
  ('tok-f1-w', '00000000-0000-0000-0000-0000000000f1', 'ios', true),
  ('tok-f2-w', '00000000-0000-0000-0000-0000000000f2', 'ios', true);

insert into push_cells (token, kind, cell) values
  ('tok-f1-w', 'nearNew', 'tdr1v'),
  ('tok-f2-w', 'nearNew', 'tdr9z');

-- f1 has two quiet dogs (>14d old, no scans/comments) -> only 1 checkIn per week
insert into dogs (id, name, sex, age_band, ear_notch, kind, approx_geohash, registered_by, status, area_label, created_at) values
  ('dog-q1', 'Biscuit', 'male', 'adult', 'no', 'street', 'tdr1v', '00000000-0000-0000-0000-0000000000f1', 'active', 'Indiranagar', now() - interval '20 days'),
  ('dog-q2', 'Milo', 'male', 'adult', 'no', 'street', 'tdr1v', '00000000-0000-0000-0000-0000000000f1', 'active', 'Indiranagar', now() - interval '18 days'),
  -- f2 has a dog created 2 days ago -> NOT eligible for checkIn
  ('dog-new', 'Chai', 'male', 'adult', 'no', 'street', 'tdr1v', '00000000-0000-0000-0000-0000000000f2', 'active', 'Koramangala', now() - interval '2 days'),
  -- new dog in f1's cell -> makes f1's Monday recap non-empty
  ('dog-cell-new', 'Tofu', 'male', 'adult', 'no', 'street', 'tdr1v', '00000000-0000-0000-0000-0000000000f2', 'active', 'Indiranagar', now() - interval '2 days');

insert into map_pins (dog_id, cell, kind, name) values
  ('dog-cell-new', 'tdr1v123', 'street', 'Tofu');

select is(public.job_weekly_checkins(), 1, 'exactly one checkIn queued (1/week/user)');
select is(
  (select user_id::text || '/' || dog_id from push_queue where kind = 'checkIn'),
  '00000000-0000-0000-0000-0000000000f1/dog-q1',
  'oldest quiet dog chosen for checkIn'
);
select is(public.job_weekly_checkins(), 0, 'running checkIn again skips user within 7d');

select is(public.job_monday_recap(), 1, 'only user with activity gets Monday recap');
select is(
  (select user_id::text || '/' || (payload->>'added') || '/' || (payload->>'area')
     from push_queue where kind = 'weeklyRecap'),
  '00000000-0000-0000-0000-0000000000f1/1/Indiranagar',
  'recap counts new dog in cell and skips empty cell user f2'
);
select is(public.job_monday_recap(), 0, 'running Monday recap again does not duplicate');

select * from finish();
rollback;
