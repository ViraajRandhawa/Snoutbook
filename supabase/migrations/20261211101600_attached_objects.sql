-- L34 (Duet 2026-12-11): a dog's owner could delete any object under the dog's folder in
-- dog-photos, the photos the dog page shows included, leaving rows that point at nothing.
-- The app only ever deletes drafts and strays (supabase_dog_repository.dart: "Storage
-- refuses it for an object a registered dog already uses"); now storage does. The service
-- (dog deletion, holds, the sweeper) is not under RLS and is unaffected.
create or replace function public.photo_attached(p_name text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from dog_photos p where p.storage_path = p_name)
$$;
revoke all on function public.photo_attached(text) from public, anon;
grant execute on function public.photo_attached(text) to authenticated;

drop policy if exists dog_photos_delete on storage.objects;
create policy dog_photos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'dog-photos'
         and not public.photo_attached(name)
         and (owner_id = (select auth.uid())::text or public.owns_dog(split_part(name, '/', 1))
              or public.my_draft_photo(name)));
