-- M41 (Duet 2026-12-11): the app had no crash reporting, and Vortex wants none that needs a
-- third-party account. The app sends its uncaught errors here through log_app_error.
--
-- Privacy: the user's uid and nothing else about them (privacy policy: no names, no
-- emails). Text is cut to size and scrubbed of anything that looks like an email address,
-- a token or a key before it is stored. Rows go after 30 days (pg_cron), and with the
-- account.
-- Abuse: signed-in callers only (a guest session counts); the same error from the same
-- person within an hour adds to one row's count; past 30 new rows an hour or 100 a day per
-- person, or 5000 a day in all, errors are dropped quietly (the call still succeeds, so a
-- crash loop can't turn into a retry loop).
create table public.app_errors (
  id          bigint generated always as identity primary key,
  uid         uuid not null references auth.users (id) on delete cascade,
  fingerprint text not null,
  kind        text not null,
  message     text not null,
  stack       text not null,
  origin      text not null,
  app_version text not null,
  platform    text not null,
  hits        int not null default 1,
  first_at    timestamptz not null default now(),
  last_at     timestamptz not null default now()
);
create index app_errors_uid on public.app_errors (uid, last_at);
create index app_errors_last on public.app_errors (last_at);
create index app_errors_fingerprint on public.app_errors (fingerprint, last_at);
alter table public.app_errors enable row level security;
revoke all on public.app_errors from anon, authenticated;

create or replace function public._scrub(t text, n int) returns text
language sql immutable set search_path = public as $$
  select left(
    regexp_replace(
      regexp_replace(
        -- Cut first (a little over, so a token at the edge is still recognised), so a
        -- huge message costs no more than a short one.
        regexp_replace(left(coalesce(t, ''), n + 256),
          '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', '<email>', 'g'),
        'eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*', '<jwt>', 'g'),
      -- 32+ token characters with a digit among the first letters: keys and hashes, not
      -- long Dart names such as supabase_account_deletion_repository.
      '(?=[A-Za-z_-]*[0-9])[A-Za-z0-9+/_=-]{32,}', '<redacted>', 'g'),
    n)
$$;
revoke all on function public._scrub(text, int) from public, anon, authenticated;

-- True when stored (or counted), false when dropped by a cap.
create or replace function public.log_app_error(
  p_kind text, p_message text, p_stack text, p_origin text, p_app_version text, p_platform text)
returns boolean
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  v_kind text := _scrub(p_kind, 120);
  v_message text := _scrub(p_message, 1000);
  v_stack text := _scrub(p_stack, 6000);
  v_fp text;
begin
  if me is null then raise exception 'sign in first' using errcode = '42501'; end if;
  -- The kind and the top frames, so the same crash on another line count or path groups.
  v_fp := md5(v_kind || '|' || array_to_string((string_to_array(v_stack, e'\n'))[1:4], '|'));
  update app_errors set hits = hits + 1, last_at = now()
   where uid = me and fingerprint = v_fp and last_at > now() - interval '1 hour'
     and hits < 1000000;
  if found then return true; end if;
  if (select count(*) from app_errors where uid = me and first_at > now() - interval '1 hour') >= 30
     or (select count(*) from app_errors where uid = me and first_at > now() - interval '1 day') >= 100
     or (select count(*) from app_errors where first_at > now() - interval '1 day') >= 5000 then
    return false;
  end if;
  insert into app_errors (uid, fingerprint, kind, message, stack, origin, app_version, platform)
  values (me, v_fp, v_kind, v_message, v_stack, _scrub(p_origin, 40), _scrub(p_app_version, 40),
          case when p_platform in ('ios', 'android') then p_platform else 'other' end);
  return true;
end $$;
revoke all on function public.log_app_error(text, text, text, text, text, text) from public, anon;
grant execute on function public.log_app_error(text, text, text, text, text, text) to authenticated;

create or replace function public.job_purge_app_errors() returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  delete from app_errors where last_at < now() - interval '30 days';
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.job_purge_app_errors() from public, anon, authenticated;
select cron.schedule('snoutbook-purge-app-errors', '30 3 * * *', 'select public.job_purge_app_errors()');
