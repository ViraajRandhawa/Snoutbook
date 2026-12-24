-- Two follow-ups on 20261224100000 (sb15's review of #251).
--
-- 1. The trigger's delete didn't use change_log_row. tg_table_name is a name, not text, and an
--    index on a text column can't serve `tbl = <name>`, so every edit read the whole log
--    through the primary key. With the cast it reads one row.
-- 2. The hourly prune could deadlock with an edit of two old items at the same moment, and
--    Postgres could then cancel the edit. The prune now leaves out rows that an edit holds
--    and never waits; the edit replaces those rows itself.

create or replace function public.tg_change_log() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r jsonb := to_jsonb(coalesce(new, old));
  v_tbl text := tg_table_name::text;
  v_id text := case v_tbl when 'scan_confirmations' then r->>'scan_id'
                          when 'map_pins' then r->>'dog_id' else r->>'id' end;
  v_seq bigint;
begin
  insert into change_log (tbl, id, dog_id) values (
    v_tbl, v_id, case v_tbl when 'dogs' then r->>'id' else r->>'dog_id' end)
  returning seq into v_seq;
  delete from change_log where tbl = v_tbl and id = v_id and seq < v_seq;
  return null;
end $$;

create function public.job_prune_change_log() returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare n int;
begin
  delete from change_log where seq in (
    select seq from change_log where at < now() - interval '2 days' for update skip locked);
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.job_prune_change_log() from public, anon, authenticated;

-- The same name: it takes the place of the old job.
select cron.schedule('snoutbook-change-log', '15 * * * *', 'select public.job_prune_change_log()');
