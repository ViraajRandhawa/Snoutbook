-- Watch everything, part 1 (sb41, Vortex's order of 2026-12-15; design OK'd by General the same day).
--
-- ops_alerts was a log: one row per event, read by the notifier (Duet) through sent_at. It
-- stays that, and rows with a fingerprint now also have a state:
--   open -> acked -> resolved. While one is open or acked, a repeat of the same fingerprint
--   bumps count and last_at instead of adding a row, so a site that is down for an hour is
--   one alert, not four. A repeat at a higher severity is news: it takes the new severity
--   and title and sets sent_at back to null, so the notifier sends it again.
-- Rows without a fingerprint (signup, app_error, storage: events) are stored as before.
--
-- Where fingerprints come from:
--   - the outside watch (tools/watch, through ops-alert with source=watch, which only the
--     watch's key may send): the fingerprint is 'watch:' and the kind (watch:down:site,
--     watch:gh:<workflow>), so the watch can only touch its own alerts. detail carries
--     severity, status and title. status 'resolved' clears the open alert. status 'ok' is a
--     heartbeat: it goes to ops_heartbeats, not ops_alerts, and every check in detail.checks
--     that has "ok": true clears the watch's open alert of that name (a check is named by kind).
--   - ops_watch() below, every 5 minutes inside the database: failed pg_cron jobs, a
--     heartbeat that stops, a burst of crash reports, and the crash-report day cap.
--
-- For the notifier and for whoever answers (Duet, General): the views ops_open and
-- ops_digest_24h, app_error_groups (crashes grouped by fingerprint), and ops_ack /
-- ops_resolve. All of it is service_role only, like ops_alerts. Retention stays as it is:
-- job_daily_sweep deletes ops_alerts rows after 90 days, log_app_error's job after 30.

alter table public.ops_alerts
  add column fingerprint text,
  add column severity    text check (severity in ('urgent', 'high', 'info')),
  add column status      text check (status in ('open', 'acked', 'resolved')),
  add column title       text,
  add column count       int not null default 1,
  add column last_at     timestamptz,
  add column acked_at    timestamptz,
  add column acked_by    text,
  add column resolved_at timestamptz,
  add column resolved_by text,
  add column note        text;
create unique index ops_alerts_open_fp on public.ops_alerts (fingerprint) where status in ('open', 'acked');

create table public.ops_heartbeats (
  name   text primary key,
  at     timestamptz not null default now(),
  detail jsonb not null default '{}'
);
alter table public.ops_heartbeats enable row level security;
revoke all on public.ops_heartbeats from anon, authenticated;

create function public._ops_rank(s text) returns int
language sql immutable set search_path = public, pg_temp
as $$ select coalesce(array_position(array['info', 'high', 'urgent'], s), 2) $$;

-- Clears the open (or acked) alert with this fingerprint. Returns how many it cleared.
create function public.ops_clear(p_fingerprint text, p_by text default 'db') returns int
language plpgsql set search_path = public, pg_temp as $$
declare n int;
begin
  update ops_alerts set status = 'resolved', resolved_at = now(), resolved_by = left(p_by, 40)
   where fingerprint = p_fingerprint and status in ('open', 'acked');
  get diagnostics n = row_count;
  return n;
end $$;

-- Raises (or repeats) an alert from inside the database (never 'watch:...'); the trigger below
-- decides whether that is a new row.
create function public.ops_raise(p_fingerprint text, p_severity text, p_title text, p_detail jsonb default '{}')
returns void language sql set search_path = public, pg_temp as $$
  insert into ops_alerts (kind, fingerprint, severity, title, detail)
  values (left(p_fingerprint, 40), left(p_fingerprint, 200), p_severity, left(p_title, 200),
          coalesce(p_detail, '{}'::jsonb) || jsonb_build_object('source', 'db'));
$$;

create function public.tg_ops_alerts_dedupe() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  st text;
  k text;
  v jsonb;
begin
  if new.fingerprint is null and new.detail ->> 'source' = 'watch' then
    new.fingerprint := 'watch:' || new.kind;
    new.severity := case when new.detail ->> 'severity' in ('urgent', 'high', 'info')
                         then new.detail ->> 'severity' else 'high' end;
    new.title := left(new.detail ->> 'title', 200);
    st := new.detail ->> 'status';
  end if;
  if new.fingerprint is null then
    return new;   -- an event: stored as before
  end if;
  perform pg_advisory_xact_lock(hashtext('ops_alerts:' || new.fingerprint));

  if st = 'ok' then   -- a heartbeat
    insert into ops_heartbeats (name, at, detail)
    values (left(substr(new.kind, strpos(new.kind, ':') + 1), 40), now(), new.detail)
    on conflict (name) do update set at = excluded.at, detail = excluded.detail;
    if jsonb_typeof(new.detail -> 'checks') = 'object' then
      for k, v in select * from jsonb_each(new.detail -> 'checks') loop
        if jsonb_typeof(v) = 'object' and v ->> 'ok' = 'true' then
          perform ops_clear('watch:' || k, 'watch');
        end if;
      end loop;
    end if;
    return null;
  elsif st = 'resolved' then
    perform ops_clear(new.fingerprint, coalesce(new.detail ->> 'source', 'db'));
    return null;
  end if;

  new.severity := coalesce(new.severity, 'high');
  update ops_alerts
     set count = count + 1, last_at = now(), detail = new.detail,
         severity = case when _ops_rank(new.severity) > _ops_rank(severity) then new.severity else severity end,
         title    = case when _ops_rank(new.severity) > _ops_rank(severity) then coalesce(new.title, title) else title end,
         sent_at  = case when _ops_rank(new.severity) > _ops_rank(severity) then null else sent_at end
   where fingerprint = new.fingerprint and status in ('open', 'acked');
  if found then
    return null;
  end if;
  new.status := 'open';
  new.last_at := new.at;
  return new;
end $$;

create trigger ops_alerts_dedupe before insert on public.ops_alerts
for each row execute function public.tg_ops_alerts_dedupe();

-- For whoever answers an alert. True when it changed the alert.
create function public.ops_ack(p_id bigint, p_by text, p_note text default null) returns boolean
language plpgsql set search_path = public, pg_temp as $$
begin
  update ops_alerts set status = 'acked', acked_at = now(), acked_by = left(p_by, 40),
         note = coalesce(left(p_note, 500), note)
   where id = p_id and status = 'open';
  return found;
end $$;

create function public.ops_resolve(p_id bigint, p_by text, p_note text default null) returns boolean
language plpgsql set search_path = public, pg_temp as $$
begin
  update ops_alerts set status = 'resolved', resolved_at = now(), resolved_by = left(p_by, 40),
         note = coalesce(left(p_note, 500), note)
   where id = p_id and status in ('open', 'acked');
  return found;
end $$;

-- The last finished run of every pg_cron job (pg_cron shows a role only its own jobs; ops_watch
-- runs as the owner of the migrations, who scheduled them).
create function public._ops_cron_last()
returns table (jobname text, status text, return_message text, end_time timestamptz)
language sql stable set search_path = public, pg_temp as $$
  select j.jobname, d.status, d.return_message, d.end_time
    from cron.job j
    cross join lateral (select status, return_message, end_time from cron.job_run_details
                         where jobid = j.jobid and end_time is not null
                         order by end_time desc limit 1) d
   where j.jobname is not null
$$;

-- Every 5 minutes (pg_cron). Each check raises while the problem is there and clears after.
create function public.ops_watch() returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r record;
  n int;
begin
  for r in select * from _ops_cron_last() loop
    if r.status = 'failed' then
      perform ops_raise('cron:' || r.jobname, 'high', format('Database job %s failed', r.jobname),
                        jsonb_build_object('error', left(r.return_message, 300), 'at', r.end_time));
    elsif r.status = 'succeeded' then
      perform ops_clear('cron:' || r.jobname, 'ops_watch');
    end if;
  end loop;
  begin   -- pg_cron keeps every run forever
    delete from cron.job_run_details where end_time < now() - interval '7 days';
  exception when others then null;
  end;

  -- A heartbeat that stops: the outside watch runs every 15 min (GitHub starts it up to ~30 min
  -- late) and daily.
  for r in select name, at,
                  case when name like '%-daily' then interval '26 hours' else interval '60 minutes' end as max_age
             from ops_heartbeats loop
    if r.at < now() - r.max_age then
      perform ops_raise('stale:' || r.name, 'high',
                        format('No heartbeat from the outside watch (%s) since %s UTC', r.name,
                               to_char(r.at at time zone 'UTC', 'DD Mon HH24:MI')),
                        jsonb_build_object('last', r.at));
    else
      perform ops_clear('stale:' || r.name, 'ops_watch');
    end if;
  end loop;

  -- Crash reports: a burst of new ones, and log_app_error's cap of 5000 new rows a day.
  select count(*) into n from app_errors where first_at > now() - interval '1 hour';
  if n >= 30 then
    perform ops_raise('spike:app_errors', 'high', format('%s new crash reports in the last hour', n),
                      jsonb_build_object('last_hour', n));
  else
    perform ops_clear('spike:app_errors', 'ops_watch');
  end if;
  select count(*) into n from app_errors where first_at > now() - interval '1 day';
  if n >= 4000 then
    perform ops_raise('cap:app_errors', 'urgent',
                      format('Crash reports: %s of the 5000 a day; past that new ones are dropped', n),
                      jsonb_build_object('last_day', n));
  else
    perform ops_clear('cap:app_errors', 'ops_watch');
  end if;
end $$;

create view public.ops_open with (security_invoker = true) as
  select id, fingerprint, kind, severity, status, title, count, at as first_at, last_at, sent_at,
         acked_at, acked_by, note, detail
    from public.ops_alerts
   where status in ('open', 'acked')
   order by public._ops_rank(severity) desc, last_at desc;

-- The last 24 hours: one line per fingerprint, or per kind for events (signups, app errors).
create view public.ops_digest_24h with (security_invoker = true) as
  select coalesce(fingerprint, kind) as what,
         (array_agg(severity order by public._ops_rank(severity) desc))[1] as severity,
         count(*) as alerts, sum(count) as times, min(at) as first_at, max(coalesce(last_at, at)) as last_at,
         bool_or(status in ('open', 'acked')) as still_open
    from public.ops_alerts
   where coalesce(last_at, at) > now() - interval '24 hours'
   group by 1
   order by 7 desc, 6 desc;

-- Crash analytics: app_errors grouped by fingerprint (the same crash for everyone).
create view public.app_error_groups with (security_invoker = true) as
  select fingerprint, kind, (array_agg(message order by last_at desc))[1] as message,
         count(distinct uid) as users, sum(hits) as hits, min(first_at) as first_at, max(last_at) as last_at,
         array_agg(distinct app_version) as versions, array_agg(distinct platform) as platforms
    from public.app_errors
   group by fingerprint, kind;

revoke all on public.ops_open, public.ops_digest_24h, public.app_error_groups from public, anon, authenticated;
grant select on public.ops_open, public.ops_digest_24h, public.app_error_groups to service_role;
revoke all on function public._ops_rank(text), public._ops_cron_last(), public.ops_clear(text, text),
  public.ops_raise(text, text, text, jsonb), public.tg_ops_alerts_dedupe(), public.ops_ack(bigint, text, text),
  public.ops_resolve(bigint, text, text), public.ops_watch() from public, anon, authenticated;
grant execute on function public._ops_rank(text), public.ops_clear(text, text), public.ops_raise(text, text, text, jsonb),
  public.ops_ack(bigint, text, text), public.ops_resolve(bigint, text, text), public.ops_watch() to service_role;

select cron.schedule('snoutbook-ops-watch', '*/5 * * * *', 'select public.ops_watch()');
