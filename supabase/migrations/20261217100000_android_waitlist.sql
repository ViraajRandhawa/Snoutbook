-- The Android closed-beta waitlist (snoutbook.in/android, General for Vortex 2026-12-17).
--
-- Google Play's closed testing invites people by their Google account, and a new developer
-- account needs at least 12 testers opted in for 14 days before it can publish. The page
-- collects that address; Vortex exports the list as a CSV for Play Console's tester list
-- (docs/06-operations/store-submission/play-store-runbook.md § 6.2). No email is sent from here.
--
-- Nobody but service_role reads or writes the table. The page calls two RPCs with the
-- publishable key:
--   join_android_waitlist   validates (format, length, both boxes ticked), is idempotent on
--                           the address, and answers joined / already / invalid / busy.
--   leave_android_waitlist  removes an address and answers 'removed' whether or not it was
--                           there, so it tells nobody what is on the list.
-- Abuse: a honeypot field (a filled one gets 'joined' and nothing is stored); every call is
-- counted per network (_net_hash: a 6-hex HMAC of cf-connecting-ip with a salt that is
-- deleted after two days, 20261215100000), 20 an hour; and at most 100 new addresses a day
-- in all, after which join answers 'busy' (fails closed).
-- Each new address raises an ops_alerts event of kind 'waitlist' (no address in it), so
-- the count shows in ops_digest_24h and the 08:00 digest.
-- Kept until the app is on the Play Store (then the table is emptied by hand) or for six
-- months, whichever comes first: job_purge_android_waitlist deletes rows older than that.

create table public.android_waitlist (
  id            bigint generated always as identity primary key,
  email         text not null unique check (email = lower(email) and char_length(email) <= 254),
  created_at    timestamptz not null default now(),
  source        text check (source ~ '^[a-z0-9_-]{1,20}$'),
  adult         boolean not null check (adult),
  email_consent boolean not null check (email_consent)
);
alter table public.android_waitlist enable row level security;
revoke all on public.android_waitlist from public, anon, authenticated;

-- Calls per network, for the hourly cap; kept about two days (the daily purge deletes tries over two days old).
create table public.android_waitlist_tries (
  net text not null,
  at  timestamptz not null default now()
);
create index android_waitlist_tries_net on public.android_waitlist_tries (net, at);
alter table public.android_waitlist_tries enable row level security;
revoke all on public.android_waitlist_tries from public, anon, authenticated;

-- True when this network may make another call (and counts this one).
create function public._waitlist_try() returns boolean
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_net text := _net_hash();
begin
  perform pg_advisory_xact_lock(hashtext('android_waitlist_try:' || v_net));
  if (select count(*) from android_waitlist_tries where net = v_net and at > now() - interval '1 hour') >= 20 then
    return false;
  end if;
  insert into android_waitlist_tries (net) values (v_net);
  return true;
end $$;

create function public._waitlist_email(p_email text) returns text
language sql immutable set search_path = public, pg_temp as $$
  select case
    when e is not null and char_length(e) <= 254 and char_length(split_part(e, '@', 1)) <= 64
     and e ~ '^[a-z0-9.!#$%&''*+/=?^_`{|}~-]+@[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*\.[a-z]{2,}$'
     and e !~ '\.\.' and left(e, 1) <> '.' and split_part(e, '@', 1) !~ '\.$'
    then e end
  from (select lower(btrim(p_email)) as e) s;
$$;

create function public.join_android_waitlist(
  p_email text, p_adult boolean, p_consent boolean,
  p_source text default null, p_website text default null)
returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_email text := _waitlist_email(left(p_email, 400));
  v_source text := lower(left(btrim(p_source), 20));
begin
  if coalesce(p_website, '') <> '' then
    return 'joined';                       -- a bot filled the hidden field
  end if;
  if not _waitlist_try() then
    return 'busy';
  end if;
  if v_email is null or p_adult is not true or p_consent is not true then
    return 'invalid';
  end if;
  if v_source !~ '^[a-z0-9_-]{1,20}$' then
    v_source := null;
  end if;

  perform pg_advisory_xact_lock(hashtext('android_waitlist'));
  if exists (select 1 from android_waitlist where email = v_email) then
    return 'already';
  end if;
  if (select count(*) from android_waitlist where created_at > now() - interval '1 day') >= 100 then
    return 'busy';
  end if;
  insert into android_waitlist (email, source, adult, email_consent)
  values (v_email, v_source, true, true);
  insert into ops_alerts (kind, detail)
  values ('waitlist', jsonb_build_object('source', coalesce(v_source, 'direct')));
  return 'joined';
end $$;

create function public.leave_android_waitlist(p_email text, p_website text default null)
returns text
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if coalesce(p_website, '') <> '' then
    return 'removed';
  end if;
  if not _waitlist_try() then
    return 'busy';
  end if;
  delete from android_waitlist where email = lower(btrim(left(p_email, 400)));
  return 'removed';
end $$;

create function public.job_purge_android_waitlist() returns void
language sql security definer set search_path = public, pg_temp as $$
  delete from android_waitlist where created_at < now() - interval '6 months';
  delete from android_waitlist_tries where at < now() - interval '2 days';
$$;

revoke all on function public._waitlist_try(), public._waitlist_email(text),
  public.join_android_waitlist(text, boolean, boolean, text, text),
  public.leave_android_waitlist(text, text), public.job_purge_android_waitlist()
  from public, anon, authenticated;
grant execute on function public.join_android_waitlist(text, boolean, boolean, text, text),
  public.leave_android_waitlist(text, text) to anon, authenticated, service_role;

select cron.schedule('snoutbook-purge-android-waitlist', '50 3 * * *', 'select public.job_purge_android_waitlist()');
