-- change_log keeps only the newest row per dog, photo, pin and confirmation (sb45).
--
-- The search index reads it as "these ids changed since my cursor" and then fetches the
-- rows themselves (store.py, _apply), so an older row for the same id says nothing the
-- newer one, with its higher seq, doesn't. Its size now follows the number of dogs, not
-- the number of edits.

delete from public.change_log c
 where exists (select 1 from public.change_log n where n.tbl = c.tbl and n.id = c.id and n.seq > c.seq);
create index change_log_row on public.change_log (tbl, id);

create or replace function public.tg_change_log() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r jsonb := to_jsonb(coalesce(new, old));
  v_id text := case tg_table_name when 'scan_confirmations' then r->>'scan_id'
                                  when 'map_pins' then r->>'dog_id' else r->>'id' end;
  v_seq bigint;
begin
  insert into change_log (tbl, id, dog_id) values (
    tg_table_name, v_id, case tg_table_name when 'dogs' then r->>'id' else r->>'dog_id' end)
  returning seq into v_seq;
  delete from change_log where tbl = tg_table_name and id = v_id and seq < v_seq;
  return null;
end $$;
