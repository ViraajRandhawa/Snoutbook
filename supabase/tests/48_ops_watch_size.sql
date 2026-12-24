-- The database or the photo storage nearly full raises one alert, and clears it after.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(7);

update app_limits set value = pg_database_size(current_database()) * 2 where key = 'db_cap_bytes';
select ops_watch_size();
select is((select count(*)::int from ops_open where fingerprint like 'size:%'), 0, 'half full: nothing');

update app_limits set value = pg_database_size(current_database()) * 10 / 8 where key = 'db_cap_bytes';
select ops_watch_size();
select ops_watch_size();
select is((select severity from ops_open where fingerprint = 'size:database'), 'high', '80 %: an alert, once');

update app_limits set value = pg_database_size(current_database()) where key = 'db_cap_bytes';
select ops_watch_size();
select is((select severity from ops_open where fingerprint = 'size:database'), 'urgent', 'full: urgent');

update app_limits set value = 1000 where key = 'storage_cap_bytes';
insert into storage.objects (bucket_id, name, metadata) values ('dog-photos', 'd1/p1.jpg', '{"size": 750}');
select ops_watch_size();
select is((select title from ops_open where fingerprint = 'size:storage'), 'Photo storage: 75% full', 'the photos too');

update app_limits set value = pg_database_size(current_database()) * 2 where key = 'db_cap_bytes';
select ops_watch_size();
select is((select count(*)::int from ops_open where fingerprint = 'size:database'), 0, 'space again: cleared');

select ok(not has_function_privilege('authenticated', 'public.ops_watch_size()', 'execute'), 'not for clients');
select is((select schedule from cron.job where jobname = 'snoutbook-ops-watch-size'), '20 * * * *', 'every hour');

select * from finish();
rollback;
