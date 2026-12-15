-- One ops webhook key per source (sb15's nit 1 on #189, 2026-12-15).
--
-- Every caller of the ops-alert edge function (Sentry, UptimeRobot, the watch in #183) shared
-- one key, so a leaked Sentry key could post as source=watch and clear the watch's alerts.
-- A key row may now name its source: ingest_ops_alert then refuses (returns false, the edge
-- function answers 403) any detail whose "source" is not that one. The edge function always
-- sets detail.source from ?source=, and a cut detail keeps it.
-- A row with no source (the legacy 'external' key) still takes any source, until the key
-- rotation (notes/sb37-rotate-ops-key.md) replaces it with one key per source and deletes it.

alter table public.ops_webhook_keys add column if not exists source text;

create or replace function public.ingest_ops_alert(p_key text, p_kind text, p_detail jsonb)
returns boolean language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare
  d jsonb := coalesce(p_detail, '{}'::jsonb);
  k ops_webhook_keys;
begin
  select * into k from ops_webhook_keys where key_hash = encode(digest(coalesce(p_key,''), 'sha256'), 'hex');
  if not found or (k.source is not null and d ->> 'source' is distinct from k.source) then
    return false;
  end if;
  if length(d::text) > 8000 then
    d := jsonb_build_object('source', d -> 'source', 'truncated', left(d::text, 4000));
  end if;
  insert into ops_alerts (kind, detail) values (left(p_kind, 40), d);
  return true;
end $$;

revoke all on function public.ingest_ops_alert(text, text, jsonb) from public, anon, authenticated;
grant execute on function public.ingest_ops_alert(text, text, jsonb) to service_role;
