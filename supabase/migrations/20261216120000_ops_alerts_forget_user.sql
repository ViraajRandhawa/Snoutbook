-- A deleted account's id leaves the ops alerts (General 2026-12-16, privacy policy clause 13.2).
--
-- The sign-up alert (tg_ops_alert_signup, 20261215110000) stores the new account's id in
-- detail.user_id, and ops_alerts rows are kept 90 days (job_daily_sweep). So an account
-- deleted the day after it was made stayed named there for three months. Now the id is
-- taken out when the account goes; the row stays (when, and how the person signed in),
-- so the count of sign-ups doesn't change.
--
-- A trigger on auth.users, like user_gone_reports (20261211101000_low_privacy.sql): it
-- runs inside delete_my_account's transaction, and for a deletion from the dashboard too.
-- No other ops_alerts writer stores an account id: app_error alerts carry the error's id
-- and signed_in only, storage and stale/cron alerts carry no person, and ingest_ops_alert
-- takes what berry and GitHub send (counts and run ids).

create or replace function public.tg_user_gone_ops_alerts() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  update public.ops_alerts set detail = detail - 'user_id'
   where kind = 'signup' and detail ->> 'user_id' = old.id::text;
  return old;
end $$;
revoke all on function public.tg_user_gone_ops_alerts() from public, anon, authenticated;
drop trigger if exists user_gone_ops_alerts on auth.users;
create trigger user_gone_ops_alerts after delete on auth.users
  for each row execute function public.tg_user_gone_ops_alerts();

-- Accounts deleted before this trigger existed (sign-up alerts have named the account since
-- 20261213040213) lose their id here too, once.
update public.ops_alerts o set detail = o.detail - 'user_id'
 where o.kind = 'signup' and o.detail ? 'user_id'
   and not exists (select 1 from auth.users u where u.id::text = o.detail ->> 'user_id');
