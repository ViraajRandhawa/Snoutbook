-- H10 (Duet 2026-12-11): a profile insert carried the sign-in name as it came. Over 40
-- characters (a long or Indic name the app counted differently) or blank, the check
-- refused it, no profile row was made, and every later name or avatar write updated
-- 0 rows (live: 9 auth users, 8 profiles).
--
-- Now the insert never fails on the name: it is trimmed, inner whitespace collapsed and
-- cut to 40 code points (char_length counts code points, the same unit as Dart's
-- String.runes), and a blank one is stored as null, meaning "not chosen yet", which the
-- app already reads as no name. A rename is cleaned the same way but may not blank it.

create or replace function public.clean_name(n text) returns text
language sql immutable set search_path = public as $$
  select nullif(btrim(left(btrim(regexp_replace(coalesce(n, ''), '\s+', ' ', 'g')), 40)), '')
$$;

alter table public.profiles alter column display_name drop not null;

create or replace function public.tg_profile_name() returns trigger
language plpgsql set search_path = public as $$
begin
  new.display_name := clean_name(new.display_name);
  if tg_op = 'UPDATE' and new.display_name is null and old.display_name is not null then
    raise exception 'name is empty' using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function public.tg_profile_name() from public, anon, authenticated;
create trigger profiles_name before insert or update of display_name on public.profiles
  for each row execute function public.tg_profile_name();

-- The people whose insert failed before this.
insert into public.profiles (id, display_name)
select u.id, public.clean_name(coalesce(u.raw_user_meta_data ->> 'display_name',
                                        u.raw_user_meta_data ->> 'full_name',
                                        u.raw_user_meta_data ->> 'name'))
  from auth.users u
 where not coalesce(u.is_anonymous, false)
   and not exists (select 1 from public.profiles p where p.id = u.id);
