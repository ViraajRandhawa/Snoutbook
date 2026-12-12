-- State for the berry upkeep jobs (ai-service/app/admin/supa/upkeep.py), which
-- replace the Modal ones on Supabase: the signup-email watermark. Service only.
create table public.upkeep_state (
  key   text primary key,
  at    timestamptz not null,
  value jsonb
);
alter table public.upkeep_state enable row level security;
revoke all on public.upkeep_state from anon, authenticated;
