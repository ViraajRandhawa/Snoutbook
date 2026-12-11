-- M37 (Duet 2026-12-11, also security review "held photos restorable"): when a key photo is
-- held, hold_photo takes the dog's hero (dogs.photo_base64) and map thumbnail down, but the
-- owner could write the very same image straight back: it passed the filter when it was
-- first sent, and /v1/images/check passes it again (it was held by reports or review, not
-- by the filter). Now a held hero's and thumbnail's hashes are refused (P0452, the app's
-- "pick another photo") until the hold is released; a rejected photo's stay refused.
create table public.refused_images (
  sha256     text primary key check (sha256 ~ '^[0-9a-f]{64}$'),
  photo_id   text not null,
  created_at timestamptz not null default now()
);
create index refused_images_photo on public.refused_images (photo_id);
alter table public.refused_images enable row level security;
revoke all on public.refused_images from anon, authenticated;

create or replace function public._image_sha(v text) returns text
language sql immutable set search_path = public as $$
  select encode(sha256(convert_to(v, 'UTF8')), 'hex')
$$;
revoke all on function public._image_sha(text) from public, anon, authenticated;

-- held_heroes gets a row exactly when hold_photo takes a hero down.
create or replace function public.tg_held_hero_refused() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into refused_images (sha256, photo_id)
  select public._image_sha(v), new.photo_id from unnest(array[new.photo_base64, new.thumb]) v
   where v is not null and v <> ''
  on conflict (sha256) do update set photo_id = excluded.photo_id;
  return new;
end $$;
revoke all on function public.tg_held_hero_refused() from public, anon, authenticated;
create trigger held_heroes_refused after insert on public.held_heroes
  for each row execute function public.tg_held_hero_refused();

-- Released (approved): the hold row goes while the photo stays, and the images are fine
-- again. Rejected: the photo row is deleted (the hold goes with it by cascade), so the
-- photo no longer exists here and its images stay refused.
create or replace function public.tg_hold_released() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from dog_photos where id = old.photo_id) then
    delete from refused_images where photo_id = old.photo_id;
  end if;
  return old;
end $$;
revoke all on function public.tg_hold_released() from public, anon, authenticated;
create trigger photo_holds_released after delete on public.photo_holds
  for each row execute function public.tg_hold_released();

-- 20261210000600's check, plus the refused list.
create or replace function public.tg_inline_image() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v text := to_jsonb(new) ->> tg_argv[0];
  h text;
begin
  if public.is_service() or v is null or v = '' then return new; end if;
  if tg_op = 'UPDATE' and v is not distinct from (to_jsonb(old) ->> tg_argv[0]) then return new; end if;
  h := public._image_sha(v);
  if exists (select 1 from refused_images where sha256 = h) then
    raise exception 'image is held for review' using errcode = 'P0452';
  end if;
  if not exists (select 1 from image_checks where sha256 = h) then
    raise exception 'image was not checked' using errcode = 'P0452';
  end if;
  return new;
end $$;
