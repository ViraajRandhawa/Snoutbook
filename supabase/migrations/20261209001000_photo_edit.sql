-- An owner adds and removes a registered dog's photos (sb26, PR #89), on Supabase.
--
-- Removing goes through the AI service (DELETE /v1/dogs/{dogId}/photos/{photoId},
-- app/admin/supa/eraser.py SupabasePhotoEraser), as on Firebase: it checks the owner,
-- keeps a dog at 2 gallery photos, refuses the key photo, and drops the row, its
-- Storage object and its search vector together. The direct delete the registrant
-- had (0100) would skip all four checks, so it goes. Nothing in the app used it.
drop policy if exists photos_delete on public.dog_photos;
revoke delete on public.dog_photos from authenticated;

-- Adding: at most 5 gallery photos (kMaxDogPhotos in the app). Nose photos, from
-- before 2026-11-13, don't count and never show. A dog loaded from Firestore with
-- more than 5 keeps them; it just can't get another.
create or replace function public.add_dog_photo(p_dog text, p_photo jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if me is null or not exists (select 1 from dogs where id = p_dog and registered_by = me and status <> 'deleted') then
    raise exception 'not your dog' using errcode = '42501';
  end if;
  -- Locks the dog, so two adds at once can't pass the cap together.
  perform 1 from dogs where id = p_dog for update;
  if (select count(*) from dog_photos where dog_id = p_dog and type in ('body', 'face')) >= 5 then
    raise exception 'too many photos' using errcode = 'P0429';
  end if;
  perform public._attach_photo(p_dog, p_photo, me);
  update dogs set updated_at = now() where id = p_dog;
end $$;
