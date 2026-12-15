-- Applied to live by Duet on 2026-12-13 through the dashboard connector, with no file in the
-- repo; written here from the live history so that tools/db_push.py finds every live name in
-- a file. Same version and name as live.
--
-- ingest_ops_alert lets the edge function ops-alert (verify_jwt off, called by outside
-- monitors with ?key=...&source=...) drop an alert into ops_alerts. It holds the service
-- role, and the RPC checks the caller's key against a SHA-256 hash in ops_webhook_keys.
--
-- ONE DIFFERENCE FROM LIVE, on purpose: live's statements also seeded the 'external' key row
-- from the key in plain text. This repo is public, so neither the key nor its hash is here.
-- On a new database, seed the row by hand as the service role (SQL editor), with a key made
-- fresh for it and kept out of every file:
--   insert into public.ops_webhook_keys (name, key_hash)
--   values ('external', encode(extensions.digest('<the key>', 'sha256'), 'hex'))
--   on conflict (name) do update set key_hash = excluded.key_hash;
-- A database without the row refuses every call (ingest_ops_alert returns false).

create table if not exists public.ops_webhook_keys (
  name text primary key,
  key_hash text not null,
  created_at timestamptz not null default now()
);
alter table public.ops_webhook_keys enable row level security;
revoke all on public.ops_webhook_keys from anon, authenticated;

create or replace function public.ingest_ops_alert(p_key text, p_kind text, p_detail jsonb)
returns boolean language plpgsql security definer set search_path = public, extensions as $$
begin
  if not exists (select 1 from ops_webhook_keys where key_hash = encode(digest(coalesce(p_key,''), 'sha256'), 'hex')) then
    return false;
  end if;
  insert into ops_alerts (kind, detail) values (left(p_kind, 40), coalesce(p_detail, '{}'::jsonb));
  return true;
end $$;
revoke all on function public.ingest_ops_alert(text, text, jsonb) from public, anon, authenticated;
grant execute on function public.ingest_ops_alert(text, text, jsonb) to service_role;
