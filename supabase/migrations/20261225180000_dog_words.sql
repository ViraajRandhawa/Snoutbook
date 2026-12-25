-- What a person writes about a dog gets the word filter (App Store guideline 1.2; General, 12-25).
--
-- Comments are filtered in the app and people's names by name_blocked (20261215190100),
-- but a dog's name and notes, the most public text there is, were not checked anywhere.
-- Its place is saved as it was typed once the phone's map finds something for it, so that
-- is checked too, and the breed, which an app of someone's own could fill with anything.
--
-- Only what is new or changed is checked: a dog already stored with such a word can still
-- be edited, archived and deleted. berry's own writes (service key, no auth.uid()) go through.

-- Real places are called Bhangi Colony, Chamar Mohalla and Lund: those words don't count there.
create or replace function public.place_blocked(p text) returns boolean
language sql immutable set search_path = public, pg_temp as $$
  select name_blocked(regexp_replace(p, '\m(bhangi|chamar|lund)\M|भंगी|चमार', ' ', 'gi'))
$$;

create or replace function public.tg_dog_words() returns trigger
language plpgsql set search_path = public, pg_temp as $$
declare
  added boolean := tg_op = 'INSERT';
begin
  if auth.uid() is null then return new; end if;
  if (added or new.name is distinct from old.name) and name_blocked(new.name)
     or (added or new.notes is distinct from old.notes) and name_blocked(new.notes)
     or (added or new.breed_label is distinct from old.breed_label) and name_blocked(new.breed_label)
     or (added or new.area_label is distinct from old.area_label) and place_blocked(new.area_label)
     or (added or new.city is distinct from old.city) and place_blocked(new.city) then
    raise exception 'words not allowed' using errcode = '23514';
  end if;
  return new;
end $$;

-- An edit runs the trigger as the person editing, who needs place_blocked for it.
revoke all on function public.tg_dog_words(), public.place_blocked(text) from public, anon, authenticated;
grant execute on function public.place_blocked(text) to authenticated, service_role;

create trigger dogs_words before insert or update of name, notes, breed_label, area_label, city on public.dogs
  for each row execute function public.tg_dog_words();
