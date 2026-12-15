-- Applied to live by Duet on 2026-12-13 through the dashboard connector, with no file in the
-- repo; written here from the live history (supabase_migrations.schema_migrations) so that
-- tools/db_push.py finds every live name in a file. Same version and name as live. The
-- statements are the ones recorded there, unchanged.
--
-- Two feeds into ops_alerts (20261209000400_jobs.sql), which the ops watch reads:
-- a new sign-up, and a new app_errors row (a new error fingerprint for one person within
-- the hour, 20261211101300_app_errors.sql). Neither may ever block what triggered it: a
-- failed insert into ops_alerts is swallowed.

-- New signups write an ops alert. Never blocks the signup if the insert fails.
create or replace function public.tg_ops_alert_signup()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  begin
    insert into public.ops_alerts (kind, detail)
    values ('signup', jsonb_build_object('user_id', new.id, 'provider', new.raw_app_meta_data->>'provider'));
  exception when others then null;
  end;
  return new;
end $$;

drop trigger if exists ops_alert_signup on auth.users;
create trigger ops_alert_signup after insert on auth.users
for each row execute function public.tg_ops_alert_signup();

-- New app error fingerprints write an ops alert.
create or replace function public.tg_ops_alert_app_error()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  begin
    insert into public.ops_alerts (kind, detail)
    values ('app_error', jsonb_build_object('app_error_id', new.id, 'kind', new.kind,
      'message', left(coalesce(new.message,''), 300), 'platform', new.platform, 'app_version', new.app_version));
  exception when others then null;
  end;
  return new;
end $$;

drop trigger if exists ops_alert_app_error on public.app_errors;
create trigger ops_alert_app_error after insert on public.app_errors
for each row execute function public.tg_ops_alert_app_error();

revoke all on function public.tg_ops_alert_signup() from public, anon, authenticated;
revoke all on function public.tg_ops_alert_app_error() from public, anon, authenticated;
