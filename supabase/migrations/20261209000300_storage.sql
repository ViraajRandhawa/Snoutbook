-- Snoutbook on Supabase, part 3: Storage buckets, their policies and our own quota stop.
--
-- dog-photos: public read by URL (CDN-cached egress; names are random ids, no user id in
--   the path). Objects are immutable: <dogId>/<photoId>.jpg, JPEG only, <= 700 KB
--   (the app normalises to <= 1280 px, ADR-0014). A client may upload only
--   * into a dog id that does not exist yet (the early upload, ADR-0045) or its own dog,
--   * under its daily cap, and
--   * while the whole project is under our cap of the free plan's 1 GB.
--   Nobody overwrites an object; the uploader or the dog's registrant deletes it.
-- Free plan: over 1 GB Supabase restricts the whole org (read-only / HTTP 402 for every
-- API call) after a grace period. Our cap stops photo uploads before that, so the rest of
-- the app keeps working (review/supabase-plan.md § 0.3).

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('dog-photos', 'dog-photos', true, 716800, array['image/jpeg'])
on conflict (id) do update set public = excluded.public, file_size_limit = excluded.file_size_limit,
                               allowed_mime_types = excluded.allowed_mime_types;

-- Settings the quota stop reads; the service may change them without a migration.
create table public.app_limits (
  key   text primary key,
  value bigint not null
);
alter table public.app_limits enable row level security;
insert into public.app_limits (key, value) values
  ('storage_cap_bytes', 870000000),      -- 85 % of 1 GiB
  ('photo_uploads_per_day', 60)
on conflict (key) do nothing;

create or replace function public.storage_bytes_used() returns bigint
language sql stable security definer set search_path = public, storage as $$
  select coalesce(sum((metadata->>'size')::bigint), 0) from storage.objects
$$;

-- May the caller upload object `p_name` into dog-photos now?
create or replace function public.photo_upload_allowed(p_name text) returns boolean
language plpgsql stable security definer set search_path = public, storage as $$
declare
  me uuid := auth.uid();
  v_dog text;
begin
  if me is null or p_name !~ '^[A-Za-z0-9_-]{1,128}/[A-Za-z0-9_-]{1,128}\.jpg$' then
    return false;
  end if;
  v_dog := split_part(p_name, '/', 1);
  if exists (select 1 from dogs where id = v_dog and (registered_by is distinct from me or status = 'deleted')) then
    return false;
  end if;
  if (select count(*) from storage.objects
       where bucket_id = 'dog-photos' and owner_id = me::text and created_at > now() - interval '1 day')
     >= (select value from app_limits where key = 'photo_uploads_per_day') then
    return false;
  end if;
  return public.storage_bytes_used() < (select value from app_limits where key = 'storage_cap_bytes');
end $$;

-- The app asks before it sends a photo, to say "Photo uploads are paused" instead of failing.
create or replace function public.photo_uploads_open() returns boolean
language sql stable security definer set search_path = public as $$
  select public.storage_bytes_used() < (select value from app_limits where key = 'storage_cap_bytes')
$$;

revoke all on function public.storage_bytes_used() from public, anon, authenticated;
revoke all on function public.photo_upload_allowed(text) from public, anon;
grant execute on function public.photo_upload_allowed(text), public.photo_uploads_open() to authenticated;

create policy dog_photos_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'dog-photos' and public.photo_upload_allowed(name));

-- Reading through the API (listing) is not needed: the public URL serves the bytes. Only
-- the uploader sees their own objects through the API, so a stray upload can be found.
create policy dog_photos_select_own on storage.objects for select to authenticated
  using (bucket_id = 'dog-photos' and owner_id = auth.uid()::text);

create policy dog_photos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'dog-photos'
         and (owner_id = auth.uid()::text or public.owns_dog(split_part(name, '/', 1))));
-- No update policy: objects are never overwritten.
