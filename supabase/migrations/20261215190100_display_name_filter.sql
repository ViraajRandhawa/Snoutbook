-- Display names get the comment filter (Duet L14, FL-44; sb39, on top of usernames).
-- A display name shows next to every comment, on the leaderboard and on "Registered by",
-- but only impersonation of Snoutbook was refused (display_name_reserved). Now a name
-- holding a word the comment filter refuses is treated the same way: refused on UPDATE,
-- stored as null on INSERT (tg_profile_name, which checks only a new or changed name).
--
-- name_blocked is ai-service/app/admin/name_filter.py's is_blocked in SQL, with the same
-- lists less "randi", a real first name (Duet L13; usernames drop it too), and two
-- differences so real names pass (General, 12-16):
--   * single letters are joined only when the whole name is single letters ("f u c k",
--     "K Y S"), so initials beside a real word ("K Y Singh") don't read as "kys";
--   * "chutia" as a whole word is allowed: it is an Assamese community and surname.
--     Comments still block it.
-- ai-service/tests/test_name_filter.py fails when these lists drift from the app's.
-- Names already stored are left alone until they change.

-- The filter's tokens: lower case, zero-width joiners dropped, digits and symbols read as
-- letters when p_leet, nukta letters read as the bare letter, split on everything but
-- a-z and Devanagari. Unlike the comment filter, single letters stay apart (initials);
-- name_blocked joins them only when the name has nothing else.
create or replace function public._name_tokens(p text, p_leet boolean) returns text[]
language plpgsql immutable set search_path = public, pg_temp as $$
declare
  s text := translate(lower(coalesce(p, '')), chr(8204) || chr(8205), '');
begin
  if p_leet then s := translate(s, '013457@$!*', 'oieastasiu'); end if;
  -- U+095C, U+095D, U+095B (precomposed) and U+093C (the combining nukta).
  s := replace(replace(replace(replace(s, chr(2396), chr(2337)), chr(2397), chr(2338)),
                       chr(2395), chr(2332)), chr(2364), '');
  return array(select w from regexp_split_to_table(
    s, '[^a-z' || chr(2304) || '-' || chr(2431) || ']+') w where w <> '');
end $$;

create or replace function public.name_blocked(p text) returns boolean
language plpgsql immutable set search_path = public, pg_temp as $$
declare
  words text[] := array[
    'cunt','cunts','bitch','bitches','whore','whores','slut','sluts','fag','fags','faggot',
    'faggots','retard','retards','retarded','kike','kikes','spic','spics','tranny','trannies',
    'paki','pakis','asshole','assholes','bastard','bastards','dickhead','twat','twats',
    'wanker','wankers','kys','fuk','fuking','fck','fcking','fking','gandu','gaandu','randwa',
    'lund','lauda','lavda','loda','lodu','harami','haramzada','haramzade','haramkhor','chamar',
    'bhangi','katua','chinki','bsdk','गांडू','गान्डू','रंडी','लंड','लौड़ा','लोडू','हरामी',
    'हरामज़ादा','हरामखोर','चमार','भंगी','कटुआ'];
  fragments text[] := array[
    'fuck','nigger','nigga','motherfuck','madarchod','maderchod','behenchod','bhenchod',
    'benchod','bhosdi','bhosad','chutiya','chutiye','chutia','मादरचोद','बहनचोद','भेनचोद',
    'भोसड़','भोसडी','चूतिया','चुतिया'];
  phrases text[] := array['kill yourself','kill urself','hope you die'];
  word_set text[];
  frag_list text[];
  phrase_list text[];
  leet boolean;
  toks text[];
  w text;
  sq text;
begin
  if p is null or btrim(p) = '' then return false; end if;
  -- The lists normalised as the text is, and each word also with every double collapsed.
  select array_agg(x) into word_set
    from unnest(words) wd, lateral (select array_to_string(_name_tokens(wd, false), ' ') n) a,
         lateral unnest(array[n, regexp_replace(n, '(.)\1+', '\1', 'g')]) x;
  select array_agg(array_to_string(_name_tokens(f, false), ' ')) into frag_list from unnest(fragments) f;
  select array_agg(' ' || array_to_string(_name_tokens(ph, false), ' ') || ' ') into phrase_list
    from unnest(phrases) ph;
  foreach leet in array array[true, false] loop
    toks := _name_tokens(p, leet);
    -- Only initials ("f u c k", "K Y S"): no real full name is that, so read them joined.
    if cardinality(toks) > 1 and not exists (select 1 from unnest(toks) t where char_length(t) > 1) then
      toks := toks || array_to_string(toks, '');
    end if;
    if exists (select 1 from unnest(phrase_list) ph
                where position(ph in ' ' || array_to_string(toks, ' ') || ' ') > 0) then
      return true;
    end if;
    foreach w in array toks loop
      if w = 'chutia' then continue; end if;  -- the surname, as a whole word
      sq := regexp_replace(w, '(.)\1{2,}', '\1', 'g');  -- stretched letters: "fuuuck"
      if w = any(word_set) or sq = any(word_set)
         or exists (select 1 from unnest(frag_list) f where position(f in w) > 0 or position(f in sq) > 0)
      then return true; end if;
    end loop;
  end loop;
  return false;
end $$;

-- display_name_reserved as in 20261215190000_usernames.sql, plus name_blocked.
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
      or name_blocked(p)
  from n
$$;

-- tg_profile_name calls display_name_reserved as the person saving their profile, and
-- since 20261211101500_advisor_hygiene a new function has no PUBLIC execute.
revoke all on function public._name_tokens(text, boolean), public.name_blocked(text) from public, anon;
grant execute on function public._name_tokens(text, boolean), public.name_blocked(text)
  to authenticated, service_role;
