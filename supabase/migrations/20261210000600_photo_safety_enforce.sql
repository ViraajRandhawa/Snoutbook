-- Photo safety, part 2 of 2 (sb29, ADR-0052): the server is the only writer of dog
-- photos. Goes live WITH the app build that uploads through the AI service: an older
-- build can no longer add photos once this is applied.
--
-- * Clients lose their Storage insert: every photo comes through the filter.
-- * _attach_photo attaches only a photo the service stored for the caller
--   (photo_checks); a held one is attached held and can't be the key photo.
-- * A new hero (dogs.photo_base64) or map thumbnail (map_pins.thumb) from a client must
--   be one the filter passed (image_checks); clearing one is always fine.

drop policy if exists dog_photos_insert on storage.objects;
revoke execute on function public.photo_upload_allowed(text) from authenticated;

-- ------------------------------------------------------------ attaching photos

-- One stored photo becomes a photo of the dog: the service must have stored it for `me`.
-- A held one is attached already held, and can't be the key photo.
create or replace function public._attach_photo(p_dog text, ph jsonb, me uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_pid text := ph->>'id';
  v_path text;
  c public.photo_checks;
begin
  if v_pid is null or v_pid !~ '^[A-Za-z0-9_-]{1,128}$' then
    raise exception 'bad photo id' using errcode = '23514';
  end if;
  v_path := p_dog || '/' || v_pid || '.jpg';
  select * into c from photo_checks
   where photo_id = v_pid and dog_id = p_dog and uid = me and verdict in ('ok', 'held');
  if c.photo_id is null or not exists (
       select 1 from storage.objects o
        where o.bucket_id = case c.verdict when 'held' then 'dog-photos-held' else 'dog-photos' end
          and o.name = v_path) then
    raise exception 'photo % was not uploaded', v_pid using errcode = '23503';
  end if;
  if c.verdict = 'held' and exists (select 1 from dogs where id = p_dog and primary_photo_id = v_pid) then
    raise exception 'photo % is waiting for review and cannot be the key photo', v_pid
      using errcode = 'P0451';
  end if;
  insert into dog_photos (id, dog_id, type, storage_path, uploaded_by, crop)
  values (v_pid, p_dog, coalesce(ph->>'type', 'body'), v_path, me, ph->'crop');
  if c.verdict = 'held' then
    insert into photo_holds (photo_id, dog_id, reason, score, moved_at)
    values (v_pid, p_dog, 'filter', c.score, now());
  end if;
end $$;
revoke all on function public._attach_photo(text, jsonb, uuid) from public, anon, authenticated;

-- A client's new hero or map thumbnail must be one the filter passed (POST
-- /v1/images/check); clearing one is always fine. The column is tg_argv[0].
create or replace function public.tg_inline_image() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v text := to_jsonb(new) ->> tg_argv[0];
begin
  if public.is_service() or v is null or v = '' then return new; end if;
  if tg_op = 'UPDATE' and v is not distinct from (to_jsonb(old) ->> tg_argv[0]) then return new; end if;
  if not exists (select 1 from image_checks where sha256 = encode(sha256(convert_to(v, 'UTF8')), 'hex')) then
    raise exception 'image was not checked' using errcode = 'P0452';
  end if;
  return new;
end $$;
create trigger dogs_hero_checked before insert or update of photo_base64 on public.dogs
  for each row execute function public.tg_inline_image('photo_base64');
create trigger pins_thumb_checked before insert or update of thumb on public.map_pins
  for each row execute function public.tg_inline_image('thumb');

