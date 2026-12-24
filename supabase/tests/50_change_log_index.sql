-- An edit finds its older change_log row through the index, however long the log is, and the
-- prune takes only what is over two days old.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(7);

insert into auth.users (id) values ('00000000-0000-0000-0000-00000000000a');
insert into dogs (id, name, sex, age_band, ear_notch, kind, registered_by) values
  ('d1', 'Moti', 'female', 'adult', 'yes', 'street', '00000000-0000-0000-0000-00000000000a');
insert into change_log (tbl, id, dog_id) select 'dogs', 'x' || i, 'x' || i from generate_series(1, 5000) i;
analyze change_log;

create function pg_temp.rows_read() returns bigint language sql volatile as $$
  select seq_tup_read + coalesce(idx_tup_fetch, 0) from pg_stat_xact_user_tables
   where relid = 'public.change_log'::regclass $$;
create temp table before as select pg_temp.rows_read() as n;
update dogs set notes = 'one' where id = 'd1';
select cmp_ok(pg_temp.rows_read() - (select n from before), '<', 50::bigint, 'an edit does not read the whole log');
select is((select count(*)::int from change_log where tbl = 'dogs' and id = 'd1'), 1, 'and still leaves one row');

update change_log set at = now() - interval '3 days' where id in ('x1', 'x2');
select is(job_prune_change_log(), 2, 'the prune takes the old rows');
select is((select count(*)::int from change_log where id in ('x1', 'x2', 'x3')), 1, 'and no others');
select is((select count(*)::int from cron.job where jobname = 'snoutbook-change-log'), 1, 'one job');
select is((select command from cron.job where jobname = 'snoutbook-change-log'),
  'select public.job_prune_change_log()', 'which runs it');
set local role authenticated;
select throws_ok('select job_prune_change_log()', '42501', null, 'no client can');
select * from finish();
rollback;
