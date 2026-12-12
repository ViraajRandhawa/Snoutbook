-- Dog photo rules (Duet 2026-12-11): H1 extras, H14, L26, L27.
--
-- H1  register_dog is idempotent: a retry whose first reply was lost (same dog id, same
--     person) returns the id instead of 23505 "dog exists". Someone else's id still 23505.
--     _attach_photo says what actually went wrong: refused by the filter (P0452, which
--     the app shows as "use another photo"), sent for another dog or person, no longer
--     stored, never uploaded (all 23503, which the app answers by uploading again).
-- H14 a photo held for review no longer counts against the 5-photo cap; at most 10
--     gallery photos in all, so held ones can't pile up without limit.
-- L26 register_dog takes 2 to 5 photos (kMinDogPhotos / kMaxDogPhotos in the app; it
--     took 0 to 10), and clients attach body or face photos only: nose photos, retired
--     2026-11-13, slipped past the gallery cap.
-- L27 a dog's key photo must be one of its own photos.

create or replace function public.register_dog(p_dog jsonb, p_photos jsonb, p_pin jsonb default null)
returns text
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  v_id text := p_dog->>'id';
  v_owner uuid;
  ph jsonb;
begin
  if me is null then raise exception 'sign in first' using errcode = '42501'; end if;
  if v_id is null or v_id !~ '^[A-Za-z0-9_-]{1,128}$' then
    raise exception 'bad dog id' using errcode = '23514';
  end if;
  select registered_by into v_owner from dogs where id = v_id;
  if found then
    if v_owner = me then return v_id; end if; -- the retry of one that went through
    raise exception 'dog exists' using errcode = '23505';
  end if;
  perform over_daily_cap(
    (select count(*) from dogs where registered_by = me and created_at > now() - interval '1 day'),
    20, 'dogs');
  if jsonb_typeof(p_photos) is distinct from 'array' or jsonb_array_length(p_photos) not between 2 and 5 then
    raise exception 'a dog needs 2 to 5 photos' using errcode = '23514';
  end if;

  insert into dogs (id, name, status, sex, age_band, ear_notch, collar, temperament_tags, notes,
                    area_label, city, home_source, place_source, place_confidence, place_evidence,
                    approx_geohash, breed_label, kind, photo_base64, nose_print_status,
                    primary_photo_id, key_photo_crop, key_photo_focus, registered_by)
  values (v_id, p_dog->>'name', 'active', p_dog->>'sex', p_dog->>'age_band', p_dog->>'ear_notch',
          p_dog->>'collar',
          case when p_dog ? 'temperament_tags'
               then array(select jsonb_array_elements_text(p_dog->'temperament_tags')) end,
          p_dog->>'notes', p_dog->>'area_label', p_dog->>'city', p_dog->>'home_source',
          p_dog->>'place_source', p_dog->>'place_confidence', p_dog->'place_evidence',
          p_dog->>'approx_geohash', p_dog->>'breed_label', p_dog->>'kind', p_dog->>'photo_base64',
          p_dog->>'nose_print_status', p_photos->0->>'id',
          p_dog->'key_photo_crop', p_dog->'key_photo_focus', me);

  for ph in select * from jsonb_array_elements(p_photos) loop
    perform public._attach_photo(v_id, ph, me);
  end loop;

  if p_pin is not null then
    insert into map_pins (dog_id, cell, thumb) values (v_id, p_pin->>'cell', p_pin->>'thumb');
  end if;
  return v_id;
end $$;

create or replace function public._attach_photo(p_dog text, ph jsonb, me uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_pid text := ph->>'id';
  v_type text := coalesce(ph->>'type', 'body');
  v_path text;
  c public.photo_checks;
  v_held boolean := false;
begin
  if v_pid is null or v_pid !~ '^[A-Za-z0-9_-]{1,128}$' then
    raise exception 'bad photo id' using errcode = '23514';
  end if;
  if v_type not in ('body', 'face') then
    raise exception 'photo % is a % photo; only body and face photos are kept', v_pid, v_type
      using errcode = '23514';
  end if;
  v_path := p_dog || '/' || v_pid || '.jpg';
  select * into c from photo_checks where photo_id = v_pid;
  if c.photo_id is not null then
    if c.uid <> me or c.dog_id <> p_dog then
      raise exception 'photo % was sent for another dog or person', v_pid using errcode = '23503';
    elsif c.verdict = 'rejected' then
      raise exception 'photo % was refused by the filter', v_pid using errcode = 'P0452';
    elsif not exists (select 1 from storage.objects o
                       where o.bucket_id = case c.verdict when 'held' then 'dog-photos-held' else 'dog-photos' end
                         and o.name = v_path) then
      raise exception 'photo % was not uploaded (no longer stored)', v_pid using errcode = '23503';
    end if;
    v_held := c.verdict = 'held';
  elsif not (
       exists (select 1 from pg_catalog.pg_policies
                where schemaname = 'storage' and tablename = 'objects' and policyname = 'dog_photos_insert')
       and exists (select 1 from storage.objects o
                    where o.bucket_id = 'dog-photos' and o.name = v_path and o.owner_id = me::text)) then
    raise exception 'photo % was not uploaded', v_pid using errcode = '23503';
  end if;
  if v_held and exists (select 1 from dogs where id = p_dog and primary_photo_id = v_pid) then
    raise exception 'photo % is waiting for review and cannot be the key photo', v_pid
      using errcode = 'P0451';
  end if;
  insert into dog_photos (id, dog_id, type, storage_path, uploaded_by, crop)
  values (v_pid, p_dog, v_type, v_path, me, ph->'crop');
  if v_held then
    insert into photo_holds (photo_id, dog_id, reason, score, moved_at)
    values (v_pid, p_dog, 'filter', c.score, now());
  end if;
end $$;
revoke all on function public._attach_photo(text, jsonb, uuid) from public, anon, authenticated;

create or replace function public.add_dog_photo(p_dog text, p_photo jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if me is null or not exists (select 1 from dogs where id = p_dog and registered_by = me and status <> 'deleted') then
    raise exception 'not your dog' using errcode = '42501';
  end if;
  -- The wrong kind of photo is refused as such, before any count.
  if coalesce(p_photo->>'type', 'body') not in ('body', 'face') then
    raise exception 'only body and face photos are kept' using errcode = '23514';
  end if;
  -- Locks the dog, so two adds at once can't pass the cap together.
  perform 1 from dogs where id = p_dog for update;
  if (select count(*) from dog_photos p where p.dog_id = p_dog and p.type in ('body', 'face')
         and not exists (select 1 from photo_holds h where h.photo_id = p.id)) >= 5 then
    raise exception 'too many photos' using errcode = 'P0429';
  end if;
  if (select count(*) from dog_photos where dog_id = p_dog and type in ('body', 'face')) >= 10 then
    raise exception 'too many photos waiting for review' using errcode = 'P0429';
  end if;
  perform public._attach_photo(p_dog, p_photo, me);
  update dogs set updated_at = now() where id = p_dog;
end $$;

-- The key photo: not a held one (as before), and from now on one of the dog's own. On
-- insert register_dog attaches the photo right after the row exists, so that is checked
-- by _attach_photo instead.
create or replace function public.tg_dog_key_not_held() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if public.is_service() or new.primary_photo_id is null then return new; end if;
  if tg_op = 'UPDATE' and new.primary_photo_id is not distinct from old.primary_photo_id then return new; end if;
  if exists (select 1 from photo_holds where photo_id = new.primary_photo_id) then
    raise exception 'photo is waiting for review and cannot be the key photo' using errcode = 'P0451';
  end if;
  if tg_op = 'UPDATE' and not exists (select 1 from dog_photos
                                       where id = new.primary_photo_id and dog_id = new.id) then
    raise exception 'the key photo must be one of the dog''s own' using errcode = '23503';
  end if;
  return new;
end $$;
