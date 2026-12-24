-- berry's alert bridge (deploy/berry/ops-bridge) reads the open alerts through the ops-alert edge
-- function, so that it needs no service_role key. It has a key of its own, bound to the source
-- 'bridge', which ingest_ops_alert refuses for every other source: a leaked bridge key shows alert
-- titles and can't post or clear anything.
--
-- A webhook key may read only when its row says so. No key can until someone adds one by hand:
--   insert into public.ops_webhook_keys (name, key_hash, source, can_read)
--   values ('bridge-2026-12', '<sha256 of the key>', 'bridge', true);
alter table public.ops_webhook_keys add column can_read boolean not null default false;

-- One line of text without addresses or ids, in case a title ever holds one.
create function public._ops_plain(t text) returns text
language sql immutable set search_path = public, pg_temp as $$
  select left(regexp_replace(regexp_replace(regexp_replace(coalesce(t, ''),
    '[^\s@]+@[^\s@]+', '<address>', 'g'),
    '[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}', '<id>', 'gi'),
    '[[:cntrl:]]+', ' ', 'g'), 200)
$$;

-- Null for a key that may not read. Otherwise:
--   alerts  the open and acked alerts, oldest first, 50 at most: key, severity, title, count
--   open    how many there are
--   events  what came in after p_after without a state (crash reports, storage), counted per kind;
--           sign-ups have their own notices. Empty when p_after is null
--   last    the p_after of the next call
-- Never the detail. Events under a minute old wait: a lower id may still be uncommitted.
create function public.read_ops_open(p_key text, p_after bigint default null) returns jsonb
language plpgsql stable security definer set search_path = public, extensions, pg_temp as $$
begin
  if not exists (select 1 from ops_webhook_keys
                  where key_hash = encode(digest(coalesce(p_key, ''), 'sha256'), 'hex') and can_read) then
    return null;
  end if;
  return jsonb_build_object(
    'alerts', (select coalesce(jsonb_agg(to_jsonb(a) order by a.id), '[]') from (
                 select id, _ops_plain(fingerprint) as key, severity, _ops_plain(title) as title, count
                   from ops_alerts where status in ('open', 'acked') order by id limit 50) a),
    'open', (select count(*) from ops_alerts where status in ('open', 'acked')),
    'events', (select coalesce(jsonb_object_agg(e.kind, e.n), '{}') from (
                 select kind, count(*) as n from ops_alerts
                  where id > p_after and at < now() - interval '1 minute'
                    and fingerprint is null and kind not in ('signup', 'waitlist')
                  group by kind) e),
    'last', greatest(coalesce(p_after, 0),
                     (select max(id) from ops_alerts where at < now() - interval '1 minute')));
end $$;

revoke all on function public._ops_plain(text), public.read_ops_open(text, bigint)
  from public, anon, authenticated;
grant execute on function public.read_ops_open(text, bigint) to service_role;
