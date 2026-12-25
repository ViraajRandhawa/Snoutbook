-- A dog's name and notes get the word filter (App Store guideline 1.2; General, 12-25).
--
-- Comments are filtered in the app and people's names by name_blocked (20261215190100),
-- but a dog's name and notes, the most public text there is, were not checked anywhere.
--
-- Only what a person writes is checked, and only when it is new or changed: a dog already
-- stored with such a word can still be edited, archived and deleted, and berry's own
-- writes (service key, no auth.uid()) go through. The place isn't checked: it comes from
-- the phone's map, and real places are called Bhangi Colony or Lund.
create or replace function public.tg_dog_words() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then return new; end if;
  if (tg_op = 'INSERT' or new.name is distinct from old.name) and name_blocked(new.name)
     or (tg_op = 'INSERT' or new.notes is distinct from old.notes) and name_blocked(new.notes) then
    raise exception 'words not allowed' using errcode = '23514';
  end if;
  return new;
end $$;
revoke all on function public.tg_dog_words() from public, anon, authenticated;

create trigger dogs_words before insert or update of name, notes on public.dogs
  for each row execute function public.tg_dog_words();
