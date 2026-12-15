-- Duet's ops feeds (live since 2026-12-13): sign-ups and new app errors land in ops_alerts,
-- outside monitors get in only with the webhook key, and no client reaches any of it.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(10);

insert into auth.users (id, raw_app_meta_data)
values ('00000000-0000-0000-0000-0000000000a1', '{"provider":"apple"}');
select is((select detail ->> 'provider' from ops_alerts
            where kind = 'signup' and detail ->> 'user_id' = '00000000-0000-0000-0000-0000000000a1'),
  'apple', 'a sign-up writes an alert');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}';
select ok(log_app_error('StateError', 'boom', e'#0 a\n#1 b', 'flutter', '1.0.0', 'ios'), 'stored');
reset role; set local request.jwt.claims = '';
select is((select detail ->> 'kind' from ops_alerts where kind = 'app_error'), 'StateError',
  'a new app error writes an alert');

insert into ops_webhook_keys (name, key_hash) values ('test', encode(digest('k-test', 'sha256'), 'hex'));
set local role service_role;
select ok(ingest_ops_alert('k-test', 'uptime', '{"down":"site"}'), 'the right key gets in');
select ok(not ingest_ops_alert('k-wrong', 'uptime', '{}'), 'a wrong key does not');
select ok(not ingest_ops_alert(null, 'uptime', '{}'), 'no key does not');
reset role;
select is((select count(*)::int from ops_alerts where kind = 'uptime'), 1, 'one alert from outside');

set local role anon;
select throws_ok($$select ingest_ops_alert('k-test', 'x', '{}')$$, '42501', null, 'anon can''t call it');
reset role;
set local role authenticated;
select throws_ok($$select * from ops_webhook_keys$$, '42501', null, 'nobody reads the key hashes');
select throws_ok($$select * from ops_alerts$$, '42501', null, 'nor the alerts');
reset role;

select * from finish();
rollback;
