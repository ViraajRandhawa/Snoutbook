-- Photo safety, part 2 of 2 (sb29, ADR-0052): the server is the only writer of dog
-- photos. Goes live WITH the app build that uploads through the AI service: an older
-- build can no longer add photos once this is applied.
--
-- * Clients lose their Storage insert: every photo comes through the filter.
-- * With the insert policy gone, _attach_photo (..._000550) attaches only a photo the
--   service stored for the caller (photo_checks); a held one is attached held.
-- * A new hero (dogs.photo_base64) or map thumbnail (map_pins.thumb) from a client must
--   be one the filter passed (image_checks); clearing one is always fine.

drop policy if exists dog_photos_insert on storage.objects;
revoke execute on function public.photo_upload_allowed(text) from authenticated;

-- ------------------------------------------------------------ attaching photos

-- _attach_photo itself is ..._000550's: it takes a photo the service stored for the
-- caller (photo_checks), and an object the caller wrote to Storage only while the
-- dog_photos_insert policy above exists. Dropping it here closes that path.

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

