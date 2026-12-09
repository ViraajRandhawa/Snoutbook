-- Storage upload guard (ownership, daily cap, our quota stop) and the pg_cron jobs.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(13);

insert into auth.users (id) values
  ('00000000-0000-0000-0000-00000000000a'), ('00000000-0000-0000-0000-00000000000b');
insert into dogs (id, name, sex, age_band, ear_notch, registered_by) values
  ('d1', 'Moti', 'female', 'adult', 'yes', '00000000-0000-0000-0000-00000000000a');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000b","role":"authenticated"}';
select ok(photo_upload_allowed('new1/p1.jpg'), 'b may upload for a dog not registered yet');
select ok(not photo_upload_allowed('d1/p1.jpg'), 'not into a''s dog');
select ok(not photo_upload_allowed('../d1/p1.jpg'), 'names are <dog>/<photo>.jpg only');
select ok(not photo_upload_allowed('new1/p1.png'), 'jpg only');
select throws_ok($$insert into storage.objects (bucket_id, name, owner_id) values ('dog-photos', 'd1/x.jpg', auth.uid()::text)$$,
  '42501', null, 'the insert policy uses the guard');
reset role; set local request.jwt.claims = '';
insert into storage.objects (bucket_id, name, owner_id, metadata)
  select 'dog-photos', 'n/' || g || '.jpg', '00000000-0000-0000-0000-00000000000b', '{"size": 10}' from generate_series(1, 60) g;
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000b","role":"authenticated"}';
select ok(not photo_upload_allowed('new1/p1.jpg'), 'sixty uploads a day');
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000a","role":"authenticated"}';
select ok(photo_uploads_open(), 'uploads open under the cap');
reset role; set local request.jwt.claims = '';
update app_limits set value = 500 where key = 'storage_cap_bytes';
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-00000000000a","role":"authenticated"}';
select ok(not photo_upload_allowed('d1/p1.jpg'), 'over our cap nobody uploads');
select ok(not photo_uploads_open(), 'and the app is told');
select throws_ok($$select job_daily_sweep()$$, '42501', null, 'jobs are not callable by clients');

-- the jobs
reset role; set local request.jwt.claims = '';
insert into scan_receipts (scan_id, uid, expire_at) values ('old', '00000000-0000-0000-0000-00000000000b', now() - interval '2 hours');
insert into scan_confirmations (scan_id, dog_id, confirmer_uid, owner_uid, answer, status, crop, scan, created_at) values
  ('c1', 'd1', '00000000-0000-0000-0000-00000000000b', '00000000-0000-0000-0000-00000000000a', 'yes', 'pending', 'x', '{}', now() - interval '31 days');
select is(job_expire_confirmations() - 'owner_changed', '{"receipts":1,"pending_meets":0,"auto_rejected":1}'::jsonb,
  'old receipts go and month-old answers are auto-rejected');
select ok(job_daily_sweep() ? 'storage_used', 'the daily sweep runs');
select is((select kind from ops_alerts), 'storage', 'the sweep warns over 70 % of the cap');

select * from finish();
rollback;
