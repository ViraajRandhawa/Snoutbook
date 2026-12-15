-- Duet's ops feeds, hardened (sb15's audit of 2026-12-15, findings 5, 6 and 7).
--
-- 5. The sign-up alert fired on every auth.users insert, unconfirmed and scripted
--    sign-ups included. It now fires once, when an account is confirmed: on insert when
--    it arrives confirmed (Apple, Google, or email with confirmation off), or when
--    email_confirmed_at goes from null to set. Anonymous users never alert.
-- 6. ingest_ops_alert stored any p_detail its caller sent. A detail over 8000 characters
--    is now stored cut, as {"truncated": <its first 4000 characters>}.
-- 7. Duet's three SECURITY DEFINER functions end their search_path with pg_temp (#154).

create or replace function public.tg_ops_alert_signup()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.email_confirmed_at is null
     or coalesce((to_jsonb(new) ->> 'is_anonymous')::boolean, false)
     or (tg_op = 'UPDATE' and old.email_confirmed_at is not null) then
    return new;
  end if;
  begin
    insert into public.ops_alerts (kind, detail)
    values ('signup', jsonb_build_object('user_id', new.id, 'provider', new.raw_app_meta_data->>'provider'));
  exception when others then null;
  end;
  return new;
end $$;

drop trigger if exists ops_alert_signup on auth.users;
create trigger ops_alert_signup after insert or update of email_confirmed_at on auth.users
for each row execute function public.tg_ops_alert_signup();

create or replace function public.ingest_ops_alert(p_key text, p_kind text, p_detail jsonb)
returns boolean language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare
  d jsonb := coalesce(p_detail, '{}'::jsonb);
begin
  if not exists (select 1 from ops_webhook_keys where key_hash = encode(digest(coalesce(p_key,''), 'sha256'), 'hex')) then
    return false;
  end if;
  if length(d::text) > 8000 then
    d := jsonb_build_object('truncated', left(d::text, 4000));
  end if;
  insert into ops_alerts (kind, detail) values (left(p_kind, 40), d);
  return true;
end $$;

-- 20261215100000 (signed-out crash reports) replaces this function with pg_temp already;
-- this covers the order where it lands later.
alter function public.tg_ops_alert_app_error() set search_path = public, pg_temp;

revoke all on function public.tg_ops_alert_signup() from public, anon, authenticated;
revoke all on function public.ingest_ops_alert(text, text, jsonb) from public, anon, authenticated;
grant execute on function public.ingest_ops_alert(text, text, jsonb) to service_role;
