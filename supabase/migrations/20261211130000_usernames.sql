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
  if v = any(reserved) or v ~ '(snoutbook|pawid)' then return 'reserved'; end if;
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
language sql security definer set search_path = public as $$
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
language plpgsql security definer set search_path = public as $$
declare me uuid := _username_caller(); v text := lower(btrim(coalesce(p_username, ''))); owner uuid;
begin
  if username_problem(p_username) is not null then return username_problem(p_username); end if;
  if not _username_rate_ok(me) then return 'rate_limited'; end if;
  select id into owner from profiles where username = v;
  return case when owner is null then 'available' when owner = me then 'yours' else 'taken' end;
end $$;

-- 'ok' | 'taken' | 'invalid' | 'reserved' | 'too_soon' | 'rate_limited'
create or replace function public.set_username(p_username text) returns text
language plpgsql security definer set search_path = public as $$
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
language sql stable security definer set search_path = public as $$
  select p.id, p.username from profiles p
   where p.id = any (p_ids[1:200]) and p.username is not null
$$;

revoke all on function public.username_problem(text), public._username_rate_ok(uuid), public._username_caller(),
  public.username_status(text), public.set_username(text), public.usernames(uuid[])
  from public, anon, authenticated;
grant execute on function public.username_status(text), public.set_username(text) to authenticated;
grant execute on function public.usernames(uuid[]) to anon, authenticated;
