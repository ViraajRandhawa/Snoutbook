-- Attach photos the AI service stored (sb31, fixes round-7 test 2026-12-10).
--
-- Since part 1 of photo safety (..._000500) the app sends photos to the AI service, which
-- scans them and writes them to Storage with the service key, so storage.objects.owner_id
-- is NULL. The _attach_photo from ..._000200 still demanded owner_id = the caller, so every
-- add_dog_photo / register_dog with a new photo failed with "photo % was not uploaded"
-- (23503 -> HTTP 409). Part 2 (..._000600) fixes this too, but it must wait for the build
-- that no longer writes to Storage itself; this one is safe to apply now, before it.
--
-- Proof that *this* person sent *this* object, either:
--   * a photo_checks row the service wrote for (photo, dog, me) after checking the
--     caller's JWT, with verdict ok (object in dog-photos) or held (object in
--     dog-photos-held; the photo is attached held, as in ADR-0052); or
--   * the old way, an object in dog-photos whose owner_id is me (an older build that
--     uploads with its own JWT), but only while clients may still write to Storage, i.e.
--     while the dog_photos_insert policy exists. Part 2 drops that policy, which closes
--     this path by itself, so a photo the filter never saw can't be attached after it.
-- Someone else's object (another uid in photo_checks, another owner_id), a refused photo
-- or a missing object fail as before.

create or replace function public._attach_photo(p_dog text, ph jsonb, me uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  v_pid text := ph->>'id';
  v_path text;
  c public.photo_checks;
  v_held boolean := false;
begin
  if v_pid is null or v_pid !~ '^[A-Za-z0-9_-]{1,128}$' then
    raise exception 'bad photo id' using errcode = '23514';
  end if;
  v_path := p_dog || '/' || v_pid || '.jpg';
  select * into c from photo_checks
   where photo_id = v_pid and dog_id = p_dog and uid = me and verdict in ('ok', 'held');
  if c.photo_id is not null and exists (
       select 1 from storage.objects o
        where o.bucket_id = case c.verdict when 'held' then 'dog-photos-held' else 'dog-photos' end
          and o.name = v_path) then
    v_held := c.verdict = 'held';
  elsif not (
       exists (select 1 from pg_catalog.pg_policies
                where schemaname = 'storage' and tablename = 'objects' and policyname = 'dog_photos_insert')
       and not exists (select 1 from photo_checks where photo_id = v_pid)
       and exists (select 1 from storage.objects o
                    where o.bucket_id = 'dog-photos' and o.name = v_path and o.owner_id = me::text)) then
    raise exception 'photo % was not uploaded', v_pid using errcode = '23503';
  end if;
  if v_held and exists (select 1 from dogs where id = p_dog and primary_photo_id = v_pid) then
    raise exception 'photo % is waiting for review and cannot be the key photo', v_pid
      using errcode = 'P0451';
  end if;
  insert into dog_photos (id, dog_id, type, storage_path, uploaded_by, crop)
  values (v_pid, p_dog, coalesce(ph->>'type', 'body'), v_path, me, ph->'crop');
  if v_held then
    insert into photo_holds (photo_id, dog_id, reason, score, moved_at)
    values (v_pid, p_dog, 'filter', c.score, now());
  end if;
end $$;
revoke all on function public._attach_photo(text, jsonb, uuid) from public, anon, authenticated;
