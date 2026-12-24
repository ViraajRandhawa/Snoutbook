-- The alert bridge's read: only a key marked can_read, only titles, nothing about a person.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(18);

delete from ops_alerts;
insert into ops_webhook_keys (name, key_hash, source) values
  ('t-watch', encode(digest('k-watch', 'sha256'), 'hex'), 'watch');
insert into ops_webhook_keys (name, key_hash, source, can_read) values
  ('t-bridge', encode(digest('k-bridge', 'sha256'), 'hex'), 'bridge', true);

select ops_raise('cap:db', 'high', 'Database at 72 %', '{"secret":"detail-text"}');
select ops_raise('odd:title', 'urgent', E'a.b@example.com and\n0f8fad5b-d9cb-469f-a165-70867728950e');
select ops_raise('gone:one', 'high', 'over');
select ops_clear('gone:one');
insert into ops_alerts (kind, at, detail) values
  ('app_error', now() - interval '5 minutes', '{"message":"detail-text"}'),
  ('app_error', now() - interval '5 minutes', '{}'), ('signup', now() - interval '5 minutes', '{}'),
  ('waitlist', now() - interval '5 minutes', '{}'), ('crash', now(), '{}');

set local role service_role;
select is(read_ops_open('k-watch'), null, 'a key that only writes reads nothing');
select is(read_ops_open('k-wrong'), null, 'nor does a wrong key');
select is(read_ops_open(null), null, 'nor no key');
select ok(not ingest_ops_alert('k-bridge', 'down:site', '{"source":"watch","status":"resolved"}'),
  'the bridge''s key can''t post as the watch');
select ok(not ingest_ops_alert('k-bridge', 'external', '{"source":"external"}'), 'nor as anyone else');
select is(read_ops_open('k-bridge') ->> 'open', '2', 'the resolved alert is not open');
select is(read_ops_open('k-bridge') #>> '{alerts,0,key}', 'cap:db', 'oldest first');
select is(read_ops_open('k-bridge') #>> '{alerts,0,title}', 'Database at 72 %', 'with its title');
select is(read_ops_open('k-bridge') #>> '{alerts,1,severity}', 'urgent', 'and severity');
select is(read_ops_open('k-bridge') #>> '{alerts,1,title}', '<address> and <id>', 'no address, id or line break');
select ok(read_ops_open('k-bridge', 0)::text !~ 'detail-text', 'never the detail');
select is(read_ops_open('k-bridge') -> 'events', '{}'::jsonb, 'the first call brings no old events');
select is(read_ops_open('k-bridge', 0) -> 'events', '{"app_error": 2}'::jsonb,
  'later ones count events per kind, without sign-ups or the last minute');
select is(read_ops_open('k-bridge', (read_ops_open('k-bridge') ->> 'last')::bigint) -> 'events', '{}'::jsonb,
  'an event is told once');
select is(read_ops_open('k-bridge', 999999999999) ->> 'last', '999999999999', 'the cursor never goes back');
reset role;
update ops_alerts set at = now() - interval '2 minutes' where kind = 'crash';
select is(read_ops_open('k-bridge', 0) #>> '{events,crash}', '1', 'a new event is told a minute later');

set local role authenticated;
select throws_ok($$select read_ops_open('k-bridge')$$, '42501', null, 'a signed-in user cannot call it');
set local role anon;
select throws_ok($$select read_ops_open('k-bridge')$$, '42501', null, 'nor a signed-out one');
select * from finish();
rollback;
