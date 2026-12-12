-- Snoutbook on Supabase, part 4: the upkeep that is only SQL, run by pg_cron inside the
-- project (no Modal, no berry). Jobs that send email or delete Storage objects
-- (report_alerts, signup_alerts, purge_deleted's photo removal, stray uploads) stay
-- with the AI service on berry (phase 2): Storage objects can't be removed from SQL.
-- Times are UTC and match deploy/modal/snoutbook_upkeep.py.

create extension if not exists pg_cron;

-- Things a person should hear about (read and emailed by the service, phase 2).
create table public.ops_alerts (
  id      bigint generated always as identity primary key,
  kind    text not null,
  detail  jsonb not null default '{}',
  at      timestamptz not null default now(),
  sent_at timestamptz
);
alter table public.ops_alerts enable row level security;

-- expire_confirmations (every six hours): receipts an hour past their 24 h, pending meets
-- after an hour (ADR-0040), a pending "yes" nobody reviewed in 30 days is auto-rejected
-- and loses its crop, and a "yes" whose dog changed hands goes (ADR-0036).
create or replace function public.job_expire_confirmations() returns jsonb
language plpgsql security definer set search_path = public as $$
declare a int; b int; c int; d int;
begin
  delete from scan_receipts where expire_at < now() - interval '1 hour';
  get diagnostics a = row_count;
  delete from pending_meets where at < now() - interval '1 hour';
  get diagnostics b = row_count;
  update scan_confirmations set status = 'rejected', reviewed_by = 'auto', reviewed_at = now(), crop = null
   where status = 'pending' and created_at < now() - interval '30 days';
  get diagnostics c = row_count;
  delete from scan_confirmations s
   where s.answer = 'yes'
     and not exists (select 1 from dogs g where g.id = s.dog_id and g.registered_by = s.owner_uid);
  get diagnostics d = row_count;
  return jsonb_build_object('receipts', a, 'pending_meets', b, 'auto_rejected', c, 'owner_changed', d);
end $$;

-- The daily sweep (recount_scores' clean-up half and account_leftovers): marks and limits
-- past their use, reports past the policy's year, the ids of gone accounts in settled
-- reports (ADR-0043), dog-board rows of dogs no longer active, and the storage watch.
create or replace function public.job_daily_sweep() returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  out jsonb := '{}';
  n int;
  used bigint := public.storage_bytes_used();
  cap bigint := (select value from app_limits where key = 'storage_cap_bytes');
begin
  delete from dog_scan_days where at < now() - interval '8 days';
  get diagnostics n = row_count; out := out || jsonb_build_object('dog_scan_days', n);
  delete from push_limits where at < now() - interval '2 days';
  get diagnostics n = row_count; out := out || jsonb_build_object('push_limits', n);
  delete from reports where expire_at < now();
  get diagnostics n = row_count; out := out || jsonb_build_object('reports', n);
  delete from report_alerts where expire_at < now();
  update reports r set reporter_id = null
   where r.handled_at is not null and r.reporter_id is not null
     and not exists (select 1 from auth.users u where u.id = r.reporter_id);
  update reports r set author_id = null
   where r.handled_at is not null and r.author_id is not null
     and not exists (select 1 from auth.users u where u.id = r.author_id);
  delete from dog_scores s where not exists (select 1 from dogs d where d.id = s.dog_id and d.status = 'active');
  get diagnostics n = row_count; out := out || jsonb_build_object('dog_scores', n);
  delete from ops_alerts where at < now() - interval '90 days';
  -- Warn at 70 % of our cap, every day it stays there.
  if used > cap * 0.7 then
    insert into ops_alerts (kind, detail) values ('storage', jsonb_build_object('used', used, 'cap', cap));
  end if;
  return out || jsonb_build_object('storage_used', used);
end $$;

revoke all on function public.job_expire_confirmations(), public.job_daily_sweep() from public, anon, authenticated;

select cron.schedule('snoutbook-expire-confirmations', '0 4,10,16,22 * * *', 'select public.job_expire_confirmations()');
select cron.schedule('snoutbook-daily-sweep', '45 21 * * *', 'select public.job_daily_sweep()');
