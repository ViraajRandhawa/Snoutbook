-- A webhook key bound to a source posts only as that source; an unbound key posts as any.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(7);

insert into ops_webhook_keys (name, key_hash, source) values
  ('sentry', encode(digest('k-sentry', 'sha256'), 'hex'), 'sentry'),
  ('watch',  encode(digest('k-watch',  'sha256'), 'hex'), 'watch');
insert into ops_webhook_keys (name, key_hash) values ('legacy', encode(digest('k-legacy', 'sha256'), 'hex'));

select ok(ingest_ops_alert('k-sentry', 'crash', '{"source":"sentry"}'), 'a sentry key posts as sentry');
select ok(not ingest_ops_alert('k-sentry', 'site:down', '{"source":"watch","status":"resolved"}'),
  'but not as the watch');
select ok(not ingest_ops_alert('k-sentry', 'crash', '{}'), 'nor with no source');
select ok(ingest_ops_alert('k-watch', 'big', jsonb_build_object('source', 'watch', 'x', repeat('y', 9000))),
  'a cut detail keeps its source and gets in');
select ok(ingest_ops_alert('k-legacy', 'site:down', '{"source":"watch"}'), 'an unbound key still posts as any source');
select is((select count(*)::int from ops_alerts where kind in ('crash', 'big', 'site:down')), 3,
  'only the three allowed calls stored a row');
select ok((select bool_or(c like 'search_path=%pg_temp') from pg_proc, unnest(proconfig) c
            where oid = 'public.ingest_ops_alert(text, text, jsonb)'::regprocedure),
  'the search_path still ends with pg_temp');

select * from finish();
rollback;
