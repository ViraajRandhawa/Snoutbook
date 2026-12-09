-- Snoutbook on Supabase, part 2: the writes that were one Firestore batch or transaction.
-- Each is SECURITY DEFINER (tables have no client insert grant), checks auth.uid() itself,
-- and runs in one transaction. Errors use SQLSTATEs the app maps: 42501 not allowed,
-- 23514 bad shape, 23503 missing target, P0429 a daily limit.

-- ---------------------------------------------------------------- register a dog

-- p_dog: the dog's fields as the app's _detailFields + place + hero + frame, snake_case.
-- p_photos: [{id, type, crop?}], the first is the key photo. Each must already be uploaded
--   by the caller to dog-photos/<dogId>/<photoId>.jpg (ADR-0045's early upload).
-- p_pin: {cell, thumb?} or null.
create or replace function public.register_dog(p_dog jsonb, p_photos jsonb, p_pin jsonb default null)
returns text
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  v_id text := p_dog->>'id';
  ph jsonb;
  n int := 0;
begin
  if me is null then raise exception 'sign in first' using errcode = '42501'; end if;
  if v_id is null or v_id !~ '^[A-Za-z0-9_-]{1,128}$' then
    raise exception 'bad dog id' using errcode = '23514';
  end if;
  if exists (select 1 from dogs where id = v_id) then
    raise exception 'dog exists' using errcode = '23505';
  end if;
  perform over_daily_cap(
    (select count(*) from dogs where registered_by = me and created_at > now() - interval '1 day'),
    20, 'dogs');
  if jsonb_typeof(p_photos) <> 'array' or jsonb_array_length(p_photos) > 10 then
    raise exception 'bad photo list' using errcode = '23514';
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
          p_dog->>'nose_print_status',
          case when jsonb_array_length(p_photos) > 0 then p_photos->0->>'id' end,
          p_dog->'key_photo_crop', p_dog->'key_photo_focus', me);

  for ph in select * from jsonb_array_elements(p_photos) loop
    perform public._attach_photo(v_id, ph, me);
    n := n + 1;
  end loop;

  if p_pin is not null then
    insert into map_pins (dog_id, cell, thumb) values (v_id, p_pin->>'cell', p_pin->>'thumb');
  end if;
  return v_id;
end $$;

-- One uploaded object becomes a photo of the dog. Not callable by clients on its own.
create or replace function public._attach_photo(p_dog text, ph jsonb, me uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_pid text := ph->>'id';
  v_path text;
begin
  if v_pid is null or v_pid !~ '^[A-Za-z0-9_-]{1,128}$' then
    raise exception 'bad photo id' using errcode = '23514';
  end if;
  v_path := p_dog || '/' || v_pid || '.jpg';
  if not exists (select 1 from storage.objects o
                 where o.bucket_id = 'dog-photos' and o.name = v_path and o.owner_id = me::text) then
    raise exception 'photo % was not uploaded', v_pid using errcode = '23503';
  end if;
  insert into dog_photos (id, dog_id, type, storage_path, uploaded_by, crop)
  values (v_pid, p_dog, coalesce(ph->>'type', 'body'), v_path, me, ph->'crop');
end $$;

-- A photo added to an existing dog by its registrant (gallery, nose print).
create or replace function public.add_dog_photo(p_dog text, p_photo jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if me is null or not exists (select 1 from dogs where id = p_dog and registered_by = me and status <> 'deleted') then
    raise exception 'not your dog' using errcode = '42501';
  end if;
  if (select count(*) from dog_photos where dog_id = p_dog) >= 12 then
    raise exception 'too many photos' using errcode = 'P0429';
  end if;
  perform public._attach_photo(p_dog, p_photo, me);
  update dogs set updated_at = now() where id = p_dog;
end $$;

-- ---------------------------------------------------------------- the scan quiz

-- UTC day number, as the rules' confirmationDay().
create or replace function public._utc_day() returns int
language sql stable as $$ select floor(extract(epoch from now()) / 86400)::int $$;

-- A pick (ADR-0038 § pick, ADR-0044 area quiz). p_dog null = "None of these".
-- The server builds `scan` and the pick's top fields from the receipt instead of checking
-- copies the phone sent (same result as the rules, less to forge).
-- p_pick: {shown_count, picked_index?, top_shown?, app_version}.
create or replace function public.submit_pick(p_scan text, p_dog text, p_pick jsonb,
                                              p_crop bytea default null, p_training_ok boolean default null)
returns text
language plpgsql security definer set search_path = public as $$
declare
  me uuid := auth.uid();
  r scan_receipts;
  v_owner uuid;
  v_row jsonb;
  v_shown int := (p_pick->>'shown_count')::int;
  v_idx int := (p_pick->>'picked_index')::int;
  v_app text := p_pick->>'app_version';
  v_scan jsonb;
  v_pick jsonb;
  q confirm_quota;
  v_day int := public._utc_day();
begin
  if me is null then raise exception 'sign in first' using errcode = '42501'; end if;
  select * into r from scan_receipts where scan_id = p_scan;
  if r.scan_id is null or r.uid <> me or now() >= r.expire_at or r.area is null then
    raise exception 'no open scan' using errcode = '42501';
  end if;
  if exists (select 1 from scan_confirmations where scan_id = p_scan) then
    raise exception 'already answered' using errcode = '23505';
  end if;
  if v_shown is null or v_shown not between 0 and 7 or v_app is null or char_length(v_app) > 32 then
    raise exception 'bad pick' using errcode = '23514';
  end if;
  if p_training_ok is not null and p_training_ok is not true then
    raise exception 'trainingOk is true or absent' using errcode = '23514';
  end if;

  if p_dog is null then
    v_scan := jsonb_build_object('scanId', p_scan, 'score', null, 'rank', null, 'breedAgreement', null,
                                 'breedTop3', r.breed_top3, 'pipelineVersion', r.pipeline_version);
    v_pick := jsonb_build_object('shownCount', v_shown, 'topDogId', r.top_dog_id, 'topScore', r.top_score,
                                 'modelId', r.model_id, 'appVersion', v_app);
    insert into scan_confirmations (scan_id, confirmer_uid, answer, status, scan, pick)
    values (p_scan, me, 'none', 'approved', v_scan, v_pick);
    return 'approved';
  end if;

  select registered_by into v_owner from dogs where id = p_dog and status <> 'deleted';
  if v_owner is null then raise exception 'no such dog' using errcode = '23503'; end if;
  v_row := coalesce(r.rows -> p_dog, r.area -> p_dog);
  if v_row is null and not (coalesce(r.mode, '') = 'area'
       and (v_owner = me or exists (select 1 from meets where uid = me and dog_id = p_dog))) then
    raise exception 'dog was not offered' using errcode = '42501';
  end if;
  v_row := coalesce(v_row, '{}'::jsonb);
  if v_shown < 1 or v_idx is null or v_idx < 0 or v_idx >= v_shown
     or jsonb_typeof(p_pick->'top_shown') is distinct from 'boolean' then
    raise exception 'bad pick' using errcode = '23514';
  end if;
  if p_crop is null or octet_length(p_crop) > 150000
     or encode(extensions.digest(p_crop, 'sha256'), 'hex') <> lower(coalesce(r.crop_sha256, '')) then
    raise exception 'crop does not match the scan' using errcode = '23514';
  end if;

  -- The quota: <= 20 pending answers a person a UTC day, counted in this transaction.
  select * into q from confirm_quota where uid = me for update;
  if q.uid is null then
    insert into confirm_quota (uid, day, count, last) values (me, v_day, 1, p_scan);
  elsif q.day <> v_day then
    update confirm_quota set day = v_day, count = 1, last = p_scan where uid = me;
  elsif q.count >= 20 then
    raise exception 'daily limit reached for answers' using errcode = 'P0429';
  else
    update confirm_quota set count = q.count + 1, last = p_scan where uid = me;
  end if;

  v_scan := jsonb_build_object('scanId', p_scan, 'score', v_row->'score', 'rank', v_row->'rank',
                               'breedAgreement', v_row->'breedAgreement',
                               'breedTop3', r.breed_top3, 'pipelineVersion', r.pipeline_version);
  v_pick := jsonb_build_object('shownCount', v_shown, 'pickedIndex', v_idx,
                               'topShown', (p_pick->>'top_shown')::boolean,
                               'topDogId', r.top_dog_id, 'topScore', r.top_score,
                               'modelId', r.model_id, 'appVersion', v_app);
  insert into scan_confirmations (scan_id, dog_id, confirmer_uid, owner_uid, answer, status, crop,
                                  scan, pick, training_ok)
  values (p_scan, p_dog, me, v_owner, 'yes', 'pending', p_crop, v_scan, v_pick, p_training_ok);
  return 'pending';
end $$;

-- "None of these" → registered a new dog: link it, once, within 24 h, to your own dog.
create or replace function public.set_new_dog(p_scan text, p_dog text) returns void
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  update scan_confirmations c set new_dog_id = p_dog
   where c.scan_id = p_scan and c.answer = 'none' and c.confirmer_uid = me and c.new_dog_id is null
     and now() < c.created_at + interval '24 hours'
     and exists (select 1 from dogs d where d.id = p_dog and d.registered_by = me);
  if not found then raise exception 'cannot link' using errcode = '42501'; end if;
end $$;

-- Admin review of a pending "yes". The crop stays only when approved with training allowed.
create or replace function public.review_confirmation(p_scan text, p_approve boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or not public.is_admin() then
    raise exception 'admins only' using errcode = '42501';
  end if;
  update scan_confirmations
     set status = case when p_approve then 'approved' else 'rejected' end,
         reviewed_by = auth.uid()::text, reviewed_at = now(),
         crop = case when p_approve and training_ok is true then crop end
   where scan_id = p_scan and status = 'pending';
  if not found then raise exception 'not pending' using errcode = '23514'; end if;
end $$;

-- ---------------------------------------------------------------- map and account

-- The map's area query: pins whose cell is in [lo, hi), at most 200 (the rules' limit).
create or replace function public.map_pins_between(p_lo text, p_hi text)
returns setof public.map_pins
language sql stable security definer set search_path = public as $$
  select * from map_pins
   where auth.uid() is not null and cell >= p_lo and cell < p_hi
   order by cell limit 200
$$;

-- Delete my account (F-014). Removing the auth user cascades through every foreign key:
-- profile, consent, blocks, scans, meets, adds, scores, confirmations made, quota, push
-- devices; dogs and photos lose their attribution (and their pins, by trigger); comments
-- become tombstones by trigger. Open reports keep ids until handled (ADR-0043).
-- The Apple token revoke happens in the AI service before it calls this for the user.
create or replace function public.delete_my_account() returns void
language plpgsql security definer set search_path = public, auth as $$
declare me uuid := auth.uid();
begin
  if me is null then raise exception 'sign in first' using errcode = '42501'; end if;
  -- archived/deleted dogs of mine keep nobody's name either
  update dogs set deleted_by = null where deleted_by = me;
  delete from auth.users where id = me;
end $$;

revoke all on function public._attach_photo(text, jsonb, uuid) from public, anon, authenticated;
revoke all on function public._utc_day() from public, anon, authenticated;
grant execute on function public.register_dog(jsonb, jsonb, jsonb), public.add_dog_photo(text, jsonb),
  public.submit_pick(text, text, jsonb, bytea, boolean), public.set_new_dog(text, text),
  public.review_confirmation(text, boolean), public.map_pins_between(text, text),
  public.delete_my_account() to authenticated;
