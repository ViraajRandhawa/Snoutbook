-- Duet security review 2026-12-11 (H1): anyone, signed in or not, could read every
-- visible photo's face embedding, model id and quality scores, and Realtime sent them in
-- every dog_photos change (Realtime drops columns the subscriber can't select). Only the
-- AI service (service role) uses them. The app has named its columns here since its
-- first Supabase build: id, type, uploaded_by, storage_path, created_at, crop.
revoke select on public.dog_photos from anon, authenticated;
grant select (id, dog_id, type, storage_path, uploaded_by, created_at, updated_at, crop)
  on public.dog_photos to anon, authenticated;
