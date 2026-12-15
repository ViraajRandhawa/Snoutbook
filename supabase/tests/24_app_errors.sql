-- M41: crash reports, capped, scrubbed, purged.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(12);

insert into auth.users (id) values ('00000000-0000-0000-0000-0000000000e1');
set local role anon;
select ok(not log_app_error('E', 'm', 's', 'zone', '1.0', 'ios'),
  'signed out with no install id: dropped (29_app_errors_signed_out.sql has the rest)');
reset role;

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000e1","role":"authenticated"}';
select ok(log_app_error('StateError', 'Bad state for asha@example.com token eyJhbGciOi.eyJzdWIiOi.sig and key sk9Xa1B2c3D4e5F6g7H8i9J0kLmNoPqRsTuVwXyZ',
  e'#0 main (package:snoutbook/main.dart:20)\n#1 run', 'flutter', '1.0.0+42', 'ios'), 'stored');
select ok(log_app_error('StateError', 'again', e'#0 main (package:snoutbook/main.dart:20)\n#1 run',
  'flutter', '1.0.0+42', 'ios'), 'the same crash');
select throws_ok($$select * from app_errors$$, '42501', null, 'nobody reads them from the app');
select ok((select bool_and(log_app_error('E' || i, 'm', 's', 'zone', '1', 'android')) from generate_series(1, 29) i),
  'up to 30 different errors an hour');
select ok(not log_app_error('E99', 'm', 's', 'zone', '1', 'android'), 'the 31st is dropped quietly');

reset role; set local request.jwt.claims = '';
select is((select hits from app_errors where kind = 'StateError'), 2, 'one row, counted twice');
select is((select message from app_errors where kind = 'StateError'),
  'Bad state for <email> token <jwt> and key <redacted>', 'no email, token or key kept');
update app_errors set last_at = now() - interval '31 days' where kind = 'StateError';
select is(job_purge_app_errors(), 1, 'gone after 30 days');
select is(length(_scrub(repeat('x', 5000000), 1000)), 1000, 'a huge text is cut');
select is(_scrub('at supabase_account_deletion_repository.dart:374', 200),
  'at supabase_account_deletion_repository.dart:374', 'long Dart names stay readable');
select ok(exists (select 1 from cron.job where jobname = 'snoutbook-purge-app-errors'), 'purged daily');

select * from finish();
rollback;
