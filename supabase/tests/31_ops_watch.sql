-- ops_alerts with a state (20261215140000_ops_watch.sql): repeats fold into one alert,
-- heartbeats clear what they saw working, ops_watch raises and clears, and no client sees any of it.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(26);

-- The outside watch's path: ops-alert -> ingest_ops_alert with detail.source = 'watch'.
insert into ops_webhook_keys (name, key_hash) values ('t30', encode(digest('k-t30', 'sha256'), 'hex'));
set local role service_role;
select ok(ingest_ops_alert('k-t30', 'down:site',
  '{"source":"watch","severity":"urgent","status":"open","title":"snoutbook.in is down","code":502}'), 'a watch alert gets in');
reset role;
select is((select format('%s %s %s %s', fingerprint, severity, status, title) from ops_alerts where kind = 'down:site'),
  'watch:down:site urgent open snoutbook.in is down', 'the fingerprint is watch: and its kind; severity, state and title come from detail');

insert into ops_alerts (kind, detail) values ('down:site', '{"source":"watch","severity":"urgent","status":"open","title":"x"}');
select is((select format('%s %s', count(*), max(count)) from ops_alerts where fingerprint = 'watch:down:site'), '1 2',
  'a repeat while open is one row, counted twice');

insert into ops_alerts (kind, detail) values ('tls:a.in', '{"source":"watch","severity":"high","status":"open","title":"13 days"}');
update ops_alerts set sent_at = now() where fingerprint = 'watch:tls:a.in';
insert into ops_alerts (kind, detail) values ('tls:a.in', '{"source":"watch","severity":"high","status":"open","title":"12 days"}');
select is((select format('%s %s %s', severity, title, sent_at is not null) from ops_alerts where fingerprint = 'watch:tls:a.in'),
  'high 13 days t', 'a repeat at the same severity is not sent again');
insert into ops_alerts (kind, detail) values ('tls:a.in', '{"source":"watch","severity":"urgent","status":"open","title":"6 days"}');
select is((select format('%s %s %s', severity, title, sent_at is null) from ops_alerts where fingerprint = 'watch:tls:a.in'),
  'urgent 6 days t', 'a rise in severity takes the new title and is sent again');
insert into ops_alerts (kind, detail) values ('tls:a.in', '{"source":"watch","severity":"high","status":"open","title":"5 days"}');
select is((select severity from ops_alerts where fingerprint = 'watch:tls:a.in'), 'urgent', 'severity never drops while open');

-- Heartbeats.
insert into ops_alerts (kind, detail) values ('down:ai', '{"source":"watch","severity":"high","status":"open","title":"ai"}');
select ops_raise('down:db', 'urgent', 'raised inside the database');
insert into ops_alerts (kind, detail) values ('heartbeat:github', '{"source":"watch","severity":"info","status":"ok",
  "checks":{"down:site":{"ok":true,"code":200},"down:ai":{"ok":false,"code":0},"down:db":{"ok":true}}}');
select is((select count(*)::int from ops_alerts where kind like 'heartbeat:%'), 0, 'a heartbeat is not an alert');
select ok((select at > now() - interval '1 minute' from ops_heartbeats where name = 'github'), 'it is a heartbeat');
select is((select status from ops_alerts where fingerprint = 'watch:down:site'), 'resolved', 'a check that works clears its alert');
select is((select status from ops_alerts where fingerprint = 'watch:down:ai'), 'open', 'a check that fails does not');
select is((select status from ops_alerts where fingerprint = 'down:db'), 'open', 'nor can the watch clear an alert it did not raise');
select lives_ok($$insert into ops_alerts (kind, detail) values ('heartbeat:github', '{"source":"watch","status":"ok","checks":"odd"}')$$,
  'odd checks are ignored');

insert into ops_alerts (kind, detail) values ('down:site', '{"source":"watch","severity":"urgent","status":"open","title":"again"}');
select is((select count(*)::int from ops_alerts where fingerprint = 'watch:down:site'), 2, 'down again after a clear is a new alert');

insert into ops_alerts (kind, detail) values ('gh:ios-testflight', '{"source":"watch","severity":"high","status":"open","title":"failed"}');
insert into ops_alerts (kind, detail) values ('gh:ios-testflight', '{"source":"watch","severity":"info","status":"resolved","title":"passes"}');
select is((select format('%s %s %s', count(*), max(status), max(resolved_by)) from ops_alerts where fingerprint = 'watch:gh:ios-testflight'),
  '1 resolved watch', 'a resolved message clears the open alert and adds no row');

-- Events are stored as before.
insert into ops_alerts (kind, detail) values ('storage', '{"used":1}'), ('storage', '{"used":2}');
select is((select format('%s %s', count(*), count(status)) from ops_alerts where kind = 'storage'), '2 0', 'events are rows, with no state');

-- Ack and resolve.
set local role service_role;
select ok(ops_ack((select id from ops_alerts where fingerprint = 'watch:down:ai'), 'duet', 'looking'), 'ack');
select ok(not ops_ack((select id from ops_alerts where fingerprint = 'watch:down:ai'), 'duet'), 'only once');
insert into ops_alerts (kind, detail) values ('down:ai', '{"source":"watch","severity":"high","status":"open","title":"ai"}');
select is((select format('%s %s %s', status, count, note) from ops_alerts where fingerprint = 'watch:down:ai'), 'acked 2 looking',
  'a repeat folds into the acked alert');
select ok(ops_resolve((select id from ops_alerts where fingerprint = 'watch:down:ai'), 'duet'), 'resolve');
select is((select count(*)::int from ops_open where fingerprint = 'watch:down:ai'), 0, 'resolved is not open');
reset role;

-- ops_watch: pg_cron jobs, heartbeats, crash reports.
select lives_ok('select * from _ops_cron_last()', 'reads pg_cron''s runs');
-- Clients can't write pg_cron's tables, so this test stands in for them (rolled back).
create temp table t30_cron (status text);
insert into t30_cron values ('failed');
create or replace function _ops_cron_last()
returns table (jobname text, status text, return_message text, end_time timestamptz)
language sql stable set search_path = public, pg_temp
as $$ select 't30-job'::text, status, 'ERROR: boom'::text, now() from t30_cron $$;
update ops_heartbeats set at = now() - interval '2 hours' where name = 'github';
insert into auth.users (id) values ('00000000-0000-0000-0000-0000000000c1');
insert into app_errors (uid, fingerprint, kind, message, stack, origin, app_version, platform)
select '00000000-0000-0000-0000-0000000000c1', 'f' || i, 'E', 'm', 's', 'flutter', '1', 'ios' from generate_series(1, 30) i;
select ops_watch();
select is((select string_agg(fingerprint || ' ' || severity, ', ' order by fingerprint) from ops_open
            where fingerprint ~ '^(cron|stale|spike|cap):'),
  'cron:t30-job high, spike:app_errors high, stale:github high', 'ops_watch raises what is wrong');

update t30_cron set status = 'succeeded';
update ops_heartbeats set at = now() where name = 'github';
delete from app_errors where uid = '00000000-0000-0000-0000-0000000000c1';
select ops_watch();
select is((select count(*)::int from ops_open where fingerprint ~ '^(cron|stale|spike|cap):'), 0, 'and clears it after');
select is((select format('%s %s', alerts, still_open) from ops_digest_24h where what = 'cron:t30-job'), '1 f',
  'the digest still shows it');

set local role authenticated;
select throws_ok($$select * from ops_open$$, '42501', null, 'no client reads the open alerts');
select throws_ok($$select * from app_error_groups$$, '42501', null, 'nor the crash groups');
reset role;

select * from finish();
rollback;
