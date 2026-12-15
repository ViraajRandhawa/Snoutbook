-- Crash reports from people who are signed out (General 2026-12-15; app side sb36).
-- log_app_error refused them, so a crash before sign-in (the first TestFlight's "felt
-- broken", with app_errors empty) was lost. Now a signed-out caller is accepted with tight
-- caps, and the report carries more of what's needed to act on it.
--
-- Signed out (anon key, no session): p_install, a random UUID the app makes once per
-- install, is required; without one the report is dropped. Caps, in rows a report may add
-- (a repeat of the same error from the same install within the hour only counts):
--   10 an hour and 30 a day per install; 20 an hour and 60 a day per network; 1000 a day
--   for all signed-out reports together; 5000 a day for everyone (as before).
-- The install id is stored only on signed-out rows, so it is never linked to an account.
-- The network is a 6-hex-digit HMAC of the client address with a random key made each
-- day (app_error_salts) and deleted after two: enough to tell networks apart for a cap,
-- not to find an address, and two days' hashes can't be matched to each other. The
-- address is cf-connecting-ip only, which Cloudflare sets and a client can't (unlike the
-- first x-forwarded-for); a request without it shares one bucket ('-') under the same caps.
-- The key changes at 00:00 UTC, so a network can send up to twice its day cap around then.
--
-- New, optional, for everyone: route (the go_router pattern; any segment with a digit
-- becomes :id), os, build, fatal, a count (1..1000, how often the phone saw it while it
-- waited to send; added to hits), when it happened (kept within the last 7 days) and the
-- app's own fingerprint (40 hex: kind + top frames, made on the phone), hashed with the kind
-- here. Without one, the database makes it as before. A repeat that is fatal marks the row
-- fatal, and the newest build, os and route are kept.
--
-- Ops alerts: at most one per fingerprint an hour, and at most 30 app-error alerts an hour,
-- so a crash that hits many people, or a flood, can't bury the other alerts. Signed-out
-- reports have their own budget (10 an hour) and their own per-fingerprint check, so
-- anyone with the public key can neither use up the signed-in alerts nor silence one by
-- sending its fingerprint first.

alter table public.app_errors
  alter column uid drop not null,
  add column install_id  uuid,
  add column net         text,
  add column route       text,
  add column os          text,
  add column build       text,
  add column fatal       boolean,
  add column happened_at timestamptz;
create index app_errors_first on public.app_errors (first_at);
create index app_errors_signed_out on public.app_errors (install_id, first_at) where uid is null;
create index app_errors_net on public.app_errors (net, first_at) where net is not null;

create table public.app_error_salts (
  day  date primary key,
  salt bytea not null
);
alter table public.app_error_salts enable row level security;
revoke all on public.app_error_salts from anon, authenticated;

create or replace function public._net_hash() returns text
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare
  h json;
  ip text;
  s bytea;
begin
  begin
    h := nullif(current_setting('request.headers', true), '')::json;
  exception when others then
    return '-';
  end;
  ip := btrim(h ->> 'cf-connecting-ip');
  if ip is null or ip = '' then return '-'; end if;
  insert into app_error_salts (day, salt) values (current_date, gen_random_bytes(16))
    on conflict (day) do nothing;
  select salt into s from app_error_salts where day = current_date;
  return left(encode(hmac(convert_to(ip, 'utf8'), s, 'sha256'), 'hex'), 6);
end $$;
revoke all on function public._net_hash() from public, anon, authenticated;

drop function public.log_app_error(text, text, text, text, text, text);

-- True when stored (or counted), false when dropped (a cap, or signed out with no install).
create function public.log_app_error(
  p_kind text, p_message text, p_stack text, p_origin text, p_app_version text, p_platform text,
  p_install text default null, p_route text default null, p_os text default null,
  p_build text default null, p_fatal boolean default null, p_count int default null,
  p_at timestamptz default null, p_fingerprint text default null)
returns boolean
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := auth.uid();
  v_install uuid;
  v_net text;
  v_kind text := _scrub(p_kind, 120);
  v_stack text := _scrub(p_stack, 6000);
  v_n int := least(greatest(coalesce(p_count, 1), 1), 1000);
  v_fp text;
  v_route text := nullif(regexp_replace(split_part(split_part(_scrub(p_route, 80), '?', 1), '#', 1),
                                        '(^|/)[^/]*[0-9][^/]*', '\1:id', 'g'), '');
  v_os text := nullif(_scrub(p_os, 40), '');
  v_build text := nullif(_scrub(p_build, 20), '');
begin
  if me is null then
    if coalesce(p_install, '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
      return false;
    end if;
    v_install := p_install::uuid;
  end if;
  v_fp := case when p_fingerprint ~ '^[0-9a-f]{40}$' then md5(v_kind || '|' || p_fingerprint)
    -- The kind and the top frames, so the same crash on another line count or path groups.
    else md5(v_kind || '|' || array_to_string((string_to_array(v_stack, e'\n'))[1:4], '|')) end;

  if me is null then
    update app_errors set hits = least(hits + v_n, 1000000), last_at = now(),
           fatal = fatal or p_fatal, build = coalesce(v_build, build), os = coalesce(v_os, os),
           route = coalesce(v_route, route)
     where uid is null and install_id = v_install and fingerprint = v_fp
       and last_at > now() - interval '1 hour';
  else
    update app_errors set hits = least(hits + v_n, 1000000), last_at = now(),
           fatal = fatal or p_fatal, build = coalesce(v_build, build), os = coalesce(v_os, os),
           route = coalesce(v_route, route)
     where uid = me and fingerprint = v_fp and last_at > now() - interval '1 hour';
  end if;
  if found then return true; end if;

  if (select count(*) from app_errors where first_at > now() - interval '1 day') >= 5000 then
    return false;
  end if;
  if me is not null then
    if (select count(*) from app_errors where uid = me and first_at > now() - interval '1 hour') >= 30
       or (select count(*) from app_errors where uid = me and first_at > now() - interval '1 day') >= 100 then
      return false;
    end if;
  else
    v_net := _net_hash();
    if (select count(*) from app_errors where uid is null and first_at > now() - interval '1 day') >= 1000
       or (select count(*) from app_errors where uid is null and install_id = v_install
             and first_at > now() - interval '1 hour') >= 10
       or (select count(*) from app_errors where uid is null and install_id = v_install
             and first_at > now() - interval '1 day') >= 30
       or (select count(*) from app_errors where net = v_net and first_at > now() - interval '1 hour') >= 20
       or (select count(*) from app_errors where net = v_net and first_at > now() - interval '1 day') >= 60 then
      return false;
    end if;
  end if;

  insert into app_errors (uid, install_id, net, fingerprint, kind, message, stack, origin, app_version,
                          platform, route, os, build, fatal, happened_at, hits)
  values (me, v_install, v_net, v_fp, v_kind, _scrub(p_message, 1000), v_stack, _scrub(p_origin, 40),
          _scrub(p_app_version, 40),
          case when p_platform in ('ios', 'android') then p_platform else 'other' end,
          v_route, v_os, v_build, p_fatal,
          least(now(), greatest(now() - interval '7 days', coalesce(p_at, now()))), v_n);
  return true;
end $$;
revoke all on function public.log_app_error(text, text, text, text, text, text, text, text, text, text,
  boolean, int, timestamptz, text) from public;
grant execute on function public.log_app_error(text, text, text, text, text, text, text, text, text, text,
  boolean, int, timestamptz, text) to anon, authenticated, service_role;

-- One alert per fingerprint an hour, 30 an hour in all (20261213040213 sent one per row).
create index ops_alerts_kind_at on public.ops_alerts (kind, at);
create index ops_alerts_app_error_fp on public.ops_alerts ((detail ->> 'fingerprint'), at)
  where kind = 'app_error';

create or replace function public.tg_ops_alert_app_error()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  begin
    if exists (select 1 from ops_alerts where kind = 'app_error' and at > now() - interval '1 hour'
                 and detail ->> 'fingerprint' = new.fingerprint
                 and (detail ->> 'signed_in')::boolean = (new.uid is not null))
       or (select count(*) from ops_alerts where kind = 'app_error' and at > now() - interval '1 hour'
             and (detail ->> 'signed_in')::boolean = (new.uid is not null))
          >= (case when new.uid is null then 10 else 30 end) then
      return new;
    end if;
    insert into public.ops_alerts (kind, detail)
    values ('app_error', jsonb_build_object('app_error_id', new.id, 'fingerprint', new.fingerprint,
      'kind', new.kind, 'message', left(coalesce(new.message, ''), 300), 'platform', new.platform,
      'app_version', new.app_version, 'build', new.build, 'route', new.route, 'fatal', new.fatal,
      'signed_in', new.uid is not null));
  exception when others then null;
  end;
  return new;
end $$;

create or replace function public.job_purge_app_errors() returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare n int;
begin
  delete from app_errors where last_at < now() - interval '30 days';
  get diagnostics n = row_count;
  delete from app_error_salts where day < current_date - 1;
  return n;
end $$;
