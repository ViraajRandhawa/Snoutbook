-- Usernames (sb39, Vortex 2026-12-11). A username is unique; a display name may repeat.
--
-- profiles.username: 3-20 characters of a-z 0-9 _ . , starting with a letter, no "..",
-- no "." at the end, stored lowercase (so uniqueness ignores case), ASCII only: an input
-- with any other character is refused before lowercasing, so no look-alike letter (Cyrillic
-- "а", the Kelvin sign that lowercases to "k") ever becomes or imitates a name. Null means
-- "not picked yet"; the app keeps working without one.
--
-- Only set_username() writes it (clients have no column grant): the caller's own row,
-- at most one change in 7 days (the first pick is free), the old name free at once.
-- username_status() checks one while typing. Both are rate-limited per person. A race for
-- one name ends in "taken" for the slower claim, never an error.
--
-- Read through usernames(ids), live from profiles, by the app wherever a name shows.
--
-- Account deletion deletes the profile (FK cascade from auth.users), which frees the name.

alter table public.profiles
  add column username text,
  add column username_set_at timestamptz,
  add constraint profiles_username_shape check (
    username is null or (username ~ '^[a-z][a-z0-9_.]{2,19}$' and username !~ '\.\.' and username !~ '\.$'));
create unique index profiles_username on public.profiles (username);

-- Why a name can't be used: null (fine), 'invalid', or 'reserved' (reserved words and
-- abuse alike, so the answer never teaches the filter).
create or replace function public.username_problem(p text) returns text
language plpgsql immutable set search_path = public as $$
declare
  v text := btrim(coalesce(p, ''));
  leet text;
  plain text;
  t text;
  -- The comment filter's whole words (app/lib/features/comments/application/
  -- comment_filter.dart), less "randi" (a name) and "katwa" (a town) (Duet L13).
  words text[] := array[
    'cunt','cunts','bitch','bitches','whore','whores','slut','sluts','fag','fags','faggot',
    'faggots','retard','retards','retarded','kike','kikes','spic','spics','tranny','trannies',
    'paki','pakis','asshole','assholes','bastard','bastards','dickhead','twat','twats','wanker',
    'wankers','kys','fuk','fuking','fck','fcking','fking',
    'gandu','gaandu','randwa','lund','lauda','lavda','loda','lodu','harami','haramzada',
    'haramzade','haramkhor','chamar','bhangi','katua','chinki','bsdk'];
  -- Its fragments (never inside an innocent word) and phrases, which a username can
  -- only hold run together.
  fragments text[] := array[
    'fuck','nigger','nigga','motherfuck','madarchod','maderchod','behenchod','bhenchod',
    'benchod','bhosdi','bhosad','chutiya','chutiye','chutia',
    'killyourself','killurself','hopeyoudie'];
  reserved text[] := array[
    'snoutbook','pawid','admin','administrator','support','help','helpdesk','official','mod',
    'mods','moderator','staff','team','root','system','sysadmin','null','undefined','none',
    'nobody','me','you','anonymous','neighbor','neighbour','aneighbor','everyone','here',
    'settings','account','accounts','security','privacy','legal','terms','api','www','mail',
    'email','info','contact','abuse','report','reports','owner','dev','test','bot','app',
    'apple','google','verified','delete','deleted'];
begin
  if v = '' or octet_length(v) <> char_length(v) then return 'invalid'; end if;  -- ASCII only
  v := lower(v);
  if v !~ '^[a-z][a-z0-9_.]{2,19}$' or v ~ '\.\.' or v ~ '\.$' then return 'invalid'; end if;
  -- Also with digits read as letters and every break and other digit dropped, so
  -- snoutb00k, snout.book, adm1n and admin_ are caught too (sb15's review).
  t := regexp_replace(translate(v, '013457', 'oieast'), '[^a-z]', '', 'g');
  -- snoutbook anywhere; pawid only at the start or as a part of its own, since it
  -- runs across real names (deepa_widanage).
  if v = any(reserved) or t = any(reserved) or v ~ 'snoutbook' or t ~ 'snoutbook' or t ~ '^pawid'
     or exists (select 1 from regexp_split_to_table(v, '[._]+') w
                 where regexp_replace(translate(w, '013457', 'oieast'), '[^a-z]', '', 'g') = 'pawid')
  then return 'reserved'; end if;
  -- Two readings, as the comment filter: digits as letters ("b1tch"), and digits as breaks.
  leet := translate(v, '013457', 'oieast');
  plain := regexp_replace(v, '[^a-z]+', '.', 'g');
  foreach t in array regexp_split_to_array(leet, '[._]+') || regexp_split_to_array(plain, '\.') loop
    -- as written or with stretched letters squeezed ("fuuuk"), against each word as
    -- written and fully collapsed ("faggggot" -> "fagot"); "pakki" stays "pakki".
    if exists (select 1 from unnest(words) w
                where w = t or w = regexp_replace(t, '(.)\1{2,}', '\1', 'g')
                   or regexp_replace(w, '(.)\1+', '\1', 'g') in (t, regexp_replace(t, '(.)\1{2,}', '\1', 'g')))
    then return 'reserved'; end if;
  end loop;
  foreach t in array array[replace(replace(leet, '.', ''), '_', ''), replace(plain, '.', '')] loop
    if exists (select 1 from unnest(fragments) f
                where position(f in t) > 0 or position(f in regexp_replace(t, '(.)\1{2,}', '\1', 'g')) > 0)
    then return 'reserved'; end if;
  end loop;
  return null;
end $$;

-- One counter per person for both RPCs: 30 calls a minute is plenty for a debounced
-- field and stops a script walking the namespace through them. (Signed-in people can
-- read profiles anyway; this is about load, not secrecy.)
create table public.username_attempts (
  user_id      uuid primary key references auth.users (id) on delete cascade,
  window_start timestamptz not null,
  n            int not null
);
alter table public.username_attempts enable row level security;

create or replace function public._username_rate_ok(p_uid uuid) returns boolean
language sql security definer set search_path = public, pg_temp as $$
  insert into username_attempts as a (user_id, window_start, n) values (p_uid, now(), 1)
  on conflict (user_id) do update set
    n = case when a.window_start > now() - interval '1 minute' then a.n + 1 else 1 end,
    window_start = case when a.window_start > now() - interval '1 minute' then a.window_start else now() end
  returning n <= 30
$$;

create or replace function public._username_caller() returns uuid
language plpgsql stable set search_path = public as $$
begin
  if auth.uid() is null or coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) then
    raise exception 'sign in first' using errcode = '42501';
  end if;
  return auth.uid();
end $$;

-- 'available' | 'yours' | 'taken' | 'invalid' | 'reserved' | 'rate_limited'
create or replace function public.username_status(p_username text) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare me uuid := _username_caller(); v text := lower(btrim(coalesce(p_username, ''))); owner uuid;
begin
  if username_problem(p_username) is not null then return username_problem(p_username); end if;
  if not _username_rate_ok(me) then return 'rate_limited'; end if;
  select id into owner from profiles where username = v;
  return case when owner is null then 'available' when owner = me then 'yours' else 'taken' end;
end $$;

-- 'ok' | 'taken' | 'invalid' | 'reserved' | 'too_soon' | 'rate_limited'
create or replace function public.set_username(p_username text) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare me uuid := _username_caller(); v text := lower(btrim(coalesce(p_username, ''))); cur profiles;
begin
  if username_problem(p_username) is not null then return username_problem(p_username); end if;
  if not _username_rate_ok(me) then return 'rate_limited'; end if;
  insert into profiles (id, display_name) values (me, null) on conflict (id) do nothing;
  select * into cur from profiles where id = me for update;
  if cur.username = v then return 'ok'; end if;  -- a retried save
  if cur.username is not null and cur.username_set_at > now() - interval '7 days' then
    return 'too_soon';
  end if;
  begin
    update profiles set username = v, username_set_at = now() where id = me;
  exception when unique_violation then
    return 'taken';
  end;
  return 'ok';
end $$;

-- Usernames for the people a screen shows (comment authors, board rows, "Registered by"),
-- read live, so a rename or a deletion shows at once and an old name never points at its
-- next owner. A function and not a column on comments/scores: it works whatever columns
-- anon may read there (sb37's H1 column grants), and nothing has to be kept in step.
-- A username is a public handle; ids come from rows the caller can already read.
create or replace function public.usernames(p_ids uuid[]) returns table (id uuid, username text)
language sql stable security definer set search_path = public, pg_temp as $$
  select p.id, p.username from profiles p
   where p.id = any (p_ids[1:200]) and p.username is not null
$$;

revoke all on function public.username_problem(text), public._username_rate_ok(uuid), public._username_caller(),
  public.username_status(text), public.set_username(text), public.usernames(uuid[])
  from public, anon, authenticated;
grant execute on function public.username_status(text), public.set_username(text) to authenticated;
grant execute on function public.usernames(uuid[]) to anon, authenticated;

-- The claim (20261209000900_claim.sql) deletes the new user's profile when the legacy one
-- exists. Someone who picked a username before their claim ran (berry was down at sign-in:
-- the claim waits for the next launch) would lose it. Same function, plus the three steps
-- marked sb39. Privileges are unchanged by create or replace.
create or replace function public.claim_legacy_account(p_legacy text, p_new uuid) returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_old uuid;
  v_un text;
  v_uat timestamptz;
  v_anon boolean;
  v_n int := 0;
  k int;
  t text;
  c text;
begin
  if p_legacy is null or p_legacy = '' or p_new is null then
    raise exception 'legacy uid and new user are required' using errcode = '22023';
  end if;
  if not exists (select 1 from auth.users where id = p_new) then
    raise exception 'no user %', p_new using errcode = '23503';
  end if;
  select id, coalesce(is_anonymous, false) into v_old, v_anon from auth.users
   where raw_app_meta_data ->> 'legacy_uid' = p_legacy and id <> p_new
   for update;
  if v_old is null then
    return 0;
  end if;
  if not v_anon then
    return -1;
  end if;

  -- A username picked before the claim goes with the person (sb39): the legacy profile wins
  -- below, and it never has one (placeholders are anonymous; set_username refuses them).
  -- Moved before the new row goes, the old row emptied first for the unique index.
  select username, username_set_at into v_un, v_uat from profiles where id = p_new;
  if v_un is not null and exists (select 1 from profiles where id = v_old and username is null) then
    update profiles set username = null, username_set_at = null where id = p_new;
    update profiles set username = v_un, username_set_at = v_uat where id = v_old;
  end if;

  -- one row per person: the legacy row replaces the new user's
  foreach t in array array['profiles:id', 'consents:user_id', 'scores:uid', 'pending_meets:uid',
                           'confirm_quota:uid'] loop
    c := split_part(t, ':', 2); t := split_part(t, ':', 1);
    execute format('delete from %I where %I = $1 and exists (select 1 from %I where %I = $2)', t, c, t, c)
      using p_new, v_old;
  end loop;
  -- one row per person and something else: drop the new user's duplicates
  delete from blocks x where x.user_id = p_new and exists
    (select 1 from blocks o where o.user_id = v_old and o.blocked_id = x.blocked_id);
  delete from blocks x where x.blocked_id = p_new and exists
    (select 1 from blocks o where o.blocked_id = v_old and o.user_id = x.user_id);
  delete from meets x where x.uid = p_new and exists
    (select 1 from meets o where o.uid = v_old and o.dog_id = x.dog_id);
  delete from dog_scan_days x where x.uid = p_new and exists
    (select 1 from dog_scan_days o where o.uid = v_old and o.dog_id = x.dog_id);

  foreach t in array array[
    'profiles:id', 'consents:user_id', 'blocks:user_id', 'blocks:blocked_id', 'dogs:registered_by',
    'dogs:deleted_by', 'dog_photos:uploaded_by', 'comments:author_id', 'reports:author_id',
    'reports:reporter_id', 'scans:scanned_by', 'scores:uid', 'dog_scan_days:uid', 'meets:uid',
    'adds:uid', 'pending_meets:uid', 'scan_receipts:uid', 'scan_confirmations:confirmer_uid',
    'scan_confirmations:owner_uid', 'confirm_quota:uid', 'push_devices:user_id'] loop
    c := split_part(t, ':', 2); t := split_part(t, ':', 1);
    execute format('update %I set %I = $1 where %I = $2', t, c, c) using p_new, v_old;
    get diagnostics k = row_count;
    v_n := v_n + k;
  end loop;
  update scan_confirmations set reviewed_by = p_new::text where reviewed_by = v_old::text;
  get diagnostics k = row_count;
  v_n := v_n + k;

  -- the new user carries the legacy uid from now on (an admin flag too, if the placeholder had it)
  update auth.users set raw_app_meta_data = coalesce(raw_app_meta_data, '{}'::jsonb)
         || jsonb_build_object('legacy_uid', p_legacy)
         || coalesce((select jsonb_build_object('admin', true) from auth.users
                       where id = v_old and (raw_app_meta_data ->> 'admin')::boolean), '{}'::jsonb)
   where id = p_new;
  delete from auth.users where id = v_old;
  return v_n;
end $$;

-- Display names that pose as the app or its team ("Snoutbook Team", "Admin", "Sn0utb00k
-- Supp0rt"): comments are signed with the display name (comment_author), so these could
-- speak for Snoutbook. The name is normalised before matching: lower case, common digit
-- and symbol swaps, everything but a-z dropped. So 'S.n.o.u.t.b.o.o.k' and 'Sn0utbook T3am'
-- match, and Hindi or Punjabi names (no a-z) never do. Asked by sb37 (security review).
-- pawid only as a word or at the start: run together it hides in real names
-- ("Deepa Widanage").
create or replace function public.display_name_reserved(p text) returns boolean
language sql immutable set search_path = public as $$
  with n as (
    select regexp_replace(translate(lower(coalesce(p, '')), '013457@$', 'oieastas'),
                          '[^a-z]', '', 'g') as v,
           array(select regexp_replace(translate(w, '013457@$', 'oieastas'), '[^a-z]', '', 'g')
                   from regexp_split_to_table(lower(coalesce(p, '')), '\s+') w) as words)
  select v ~ 'snoutbook' or v ~ '^(the)?pawid' or 'pawid' = any(words)
      or v ~ ('^(the)?(official)?(admin|admins|administrator|administrators|support|helpdesk|'
              'moderator|moderators|mod|mods|staff|team|official|system|sysadmin|root|'
              'founder|ceo)(team|staff|support|official)?$')
  from n
$$;
-- tg_profile_name calls this as the person saving their profile. Since
-- 20261211101500_advisor_hygiene a new function has no PUBLIC execute, so without this
-- grant every profile save fails with 42501.
grant execute on function public.display_name_reserved(text) to authenticated, service_role;

-- sb37's trigger (20261211100200_profile_name.sql) plus the check. A new name that is
-- reserved: refused on UPDATE (the app says to pick another), stored as null on INSERT
-- (sign-in must never fail; the app then asks for a name). A name already stored is left
-- alone when it doesn't change.
create or replace function public.tg_profile_name() returns trigger
language plpgsql set search_path = public as $$
begin
  new.display_name := clean_name(new.display_name);
  if tg_op = 'UPDATE' and new.display_name is null and old.display_name is not null then
    raise exception 'name is empty' using errcode = '23514';
  end if;
  -- Only a new or changed name is checked: an avatar or other write leaves it alone
  -- (sb15's #195 review: the check is not free).
  if new.display_name is not null
     and (tg_op = 'INSERT' or new.display_name is distinct from old.display_name) then
    if display_name_reserved(new.display_name) then
      if tg_op = 'INSERT' then
        new.display_name := null;
      else
        raise exception 'name is reserved' using errcode = '23514';
      end if;
    end if;
  end if;
  return new;
end $$;
revoke all on function public.tg_profile_name() from public, anon, authenticated;

