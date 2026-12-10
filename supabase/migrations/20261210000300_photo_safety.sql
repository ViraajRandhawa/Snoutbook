-- Photo safety (sb29, ADR-0051): no explicit or sexual image becomes a dog photo, and one
-- that slips through can be reported and taken down fast (App Store guideline 1.2).
--
-- * The server is the only writer of dog photos. The app sends each photo to the AI
--   service (PUT /v1/dogs/{dogId}/photos/{photoId}), which checks the caps, runs the NSFW
--   filter and stores the photo itself: clean -> dog-photos (public), borderline ->
--   dog-photos-held (private), explicit -> nowhere (422 PHOTO_NOT_ALLOWED). It leaves a
--   photo_checks row; _attach_photo attaches only a photo that has one. Clients lose
--   their Storage insert.
-- * The inline copies of the key photo (dogs.photo_base64, map_pins.thumb) are written
--   by the client, so each new value must have passed POST /v1/images/check first: the
--   service records the sha256 of the exact base64 text in image_checks.
-- * A held photo (photo_holds) is hidden from everyone: the photos_read policy, the
--   search index (change_log) and, for the key photo, the hero and map thumbnail
--   (stashed in held_heroes until a reviewer approves).
-- * Reports may name a photo. N distinct open reporters (app_limits.photo_report_hide_at)
--   or one trusted reviewer hold it at once. Vortex approves or removes with
--   `python -m app.admin.supa.photo_review`.

-- ------------------------------------------------------------ Storage: server-only writes

drop policy if exists dog_photos_insert on storage.objects;
revoke execute on function public.photo_upload_allowed(text) from authenticated;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('dog-photos-held', 'dog-photos-held', false, 716800, array['image/jpeg'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit,
                               allowed_mime_types = excluded.allowed_mime_types;

insert into public.app_limits (key, value) values
  ('photo_report_hide_at', 3)            -- distinct open reporters that hide a photo
on conflict (key) do nothing;

-- One row per photo the service stored (or refused) for a person. The daily upload cap
-- counts these; _attach_photo needs one. Service-only.
create table public.photo_checks (
  photo_id   text primary key check (photo_id ~ '^[A-Za-z0-9_-]{1,128}$'),
  dog_id     text not null check (dog_id ~ '^[A-Za-z0-9_-]{1,128}$'),
  uid        uuid not null references auth.users (id) on delete cascade,
  verdict    text not null check (verdict in ('ok', 'held', 'rejected')),
  score      real not null check (score between 0 and 1),
  model_id   text not null check (char_length(model_id) <= 128),
  created_at timestamptz not null default now()
);
create index photo_checks_uid on public.photo_checks (uid, created_at);
alter table public.photo_checks enable row level security;

-- sha256 (hex) of a hero or map thumbnail's base64 text the filter passed. Service-only.
create table public.image_checks (
  sha256     text primary key check (sha256 ~ '^[0-9a-f]{64}$'),
  uid        uuid references auth.users (id) on delete cascade,
  score      real not null check (score between 0 and 1),
  created_at timestamptz not null default now()
);
create index image_checks_created on public.image_checks (created_at);
alter table public.image_checks enable row level security;

-- May `p_uid` store photo `p_photo` of dog `p_dog` now? null = yes, else why not.
-- The service's twin of photo_upload_allowed (which read the caller's JWT).
create or replace function public.photo_upload_check(p_uid uuid, p_dog text, p_photo text) returns text
language plpgsql stable security definer set search_path = public as $$
begin
  if p_uid is null or p_dog !~ '^[A-Za-z0-9_-]{1,128}$' or p_photo !~ '^[A-Za-z0-9_-]{1,128}$' then
    return 'bad-name';
  end if;
  if exists (select 1 from dogs where id = p_dog and (registered_by is distinct from p_uid or status = 'deleted')) then
    return 'not-your-dog';
  end if;
  -- Attached photos are immutable; a draft is its uploader's alone.
  if exists (select 1 from dog_photos where id = p_photo)
     or exists (select 1 from photo_checks where photo_id = p_photo and (uid <> p_uid or dog_id <> p_dog)) then
    return 'exists';
  end if;
  if (select count(*) from photo_checks where uid = p_uid and created_at > now() - interval '1 day')
     >= (select value from app_limits where key = 'photo_uploads_per_day') then
    return 'daily-cap';
  end if;
  if public.storage_bytes_used() >= (select value from app_limits where key = 'storage_cap_bytes') then
    return 'storage-cap';
  end if;
  return null;
end $$;
revoke all on function public.photo_upload_check(uuid, text, text) from public, anon, authenticated;

-- The person who had a draft stored may still delete it (the app's discard and stray
-- clean-up): the service is the object's owner now, so owner_id no longer says who.
create or replace function public.my_draft_photo(p_name text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from photo_checks c
                 where c.uid = auth.uid() and c.dog_id || '/' || c.photo_id || '.jpg' = p_name)
     and not exists (select 1 from dog_photos p where p.storage_path = p_name)
$$;
revoke all on function public.my_draft_photo(text) from public, anon;
grant execute on function public.my_draft_photo(text) to authenticated;

-- A delete must see the row first (RLS applies the select policies to DELETE ... WHERE).
drop policy if exists dog_photos_select_own on storage.objects;
create policy dog_photos_select_own on storage.objects for select to authenticated
  using (bucket_id = 'dog-photos' and (owner_id = auth.uid()::text or public.my_draft_photo(name)));
drop policy if exists dog_photos_delete on storage.objects;
create policy dog_photos_delete on storage.objects for delete to authenticated
  using (bucket_id = 'dog-photos'
         and (owner_id = auth.uid()::text or public.owns_dog(split_part(name, '/', 1))
              or public.my_draft_photo(name)));

-- ------------------------------------------------------------ holds

create table public.photo_holds (
  photo_id    text primary key references public.dog_photos (id) on delete cascade,
  dog_id      text not null references public.dogs (id) on delete cascade,
  reason      text not null check (reason in ('filter', 'reports', 'reviewer', 'admin')),
  score       real,
  created_at  timestamptz not null default now(),
  moved_at    timestamptz,               -- object is in dog-photos-held
  notified_at timestamptz                -- Vortex was pinged about it
);
create index photo_holds_dog on public.photo_holds (dog_id);
alter table public.photo_holds enable row level security;

-- While its key photo is held, a dog's hero and map thumbnail wait here.
create table public.held_heroes (
  dog_id       text primary key references public.dogs (id) on delete cascade,
  photo_id     text not null,
  photo_base64 text,
  thumb        text,
  created_at   timestamptz not null default now()
);
alter table public.held_heroes enable row level security;

create or replace function public.photo_held(p_photo text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from photo_holds where photo_id = p_photo)
$$;
grant execute on function public.photo_held(text) to anon, authenticated;

drop policy if exists photos_read on public.dog_photos;
create policy photos_read on public.dog_photos for select to anon, authenticated
  using (public.dog_visible(dog_id) and not public.photo_held(id));

-- A hold or its release changes what the index may hold: logged as the photo's change.
create or replace function public.tg_hold_log() returns trigger
language plpgsql security definer set search_path = public as $$
declare r public.photo_holds;
begin
  if tg_op = 'DELETE' then r := old; else r := new; end if;
  insert into change_log (tbl, id, dog_id) values ('dog_photos', r.photo_id, r.dog_id);
  return null;
end $$;
create trigger photo_holds_log after insert or delete on public.photo_holds
  for each row execute function public.tg_hold_log();

-- Hold a photo: hidden at once; if it is the key photo, the hero and thumbnail go too.
-- The bytes move to dog-photos-held with the next upkeep (`photo_review sweep`).
-- True when this call made the hold.
create or replace function public.hold_photo(p_photo text, p_reason text, p_score real default null)
returns boolean
language plpgsql security definer set search_path = public as $$
declare v_dog text;
begin
  select dog_id into v_dog from dog_photos where id = p_photo;
  if v_dog is null then return false; end if;
  insert into photo_holds (photo_id, dog_id, reason, score) values (p_photo, v_dog, p_reason, p_score)
  on conflict (photo_id) do nothing;
  if not found then return false; end if;
  if exists (select 1 from dogs where id = v_dog and primary_photo_id = p_photo) then
    insert into held_heroes (dog_id, photo_id, photo_base64, thumb)
    select d.id, p_photo, d.photo_base64, (select thumb from map_pins where dog_id = d.id)
      from dogs d where d.id = v_dog
    on conflict (dog_id) do nothing;
    update dogs set photo_base64 = null where id = v_dog and photo_base64 is not null;
    update map_pins set thumb = null where dog_id = v_dog and thumb is not null;
  end if;
  return true;
end $$;
revoke all on function public.hold_photo(text, text, real) from public, anon, authenticated;

-- Release a hold (approved): the hero and thumbnail come back if nobody replaced them.
create or replace function public.release_photo(p_photo text) returns boolean
language plpgsql security definer set search_path = public as $$
declare h public.held_heroes;
begin
  delete from photo_holds where photo_id = p_photo;
  if not found then return false; end if;
  select * into h from held_heroes where photo_id = p_photo;
  if h.dog_id is not null then
    update dogs set photo_base64 = h.photo_base64
     where id = h.dog_id and photo_base64 is null and primary_photo_id = p_photo;
    update map_pins set thumb = h.thumb where dog_id = h.dog_id and thumb is null;
    delete from held_heroes where dog_id = h.dog_id;
  end if;
  update reports set handled_at = now() where photo_id = p_photo and handled_at is null;
  return true;
end $$;
revoke all on function public.release_photo(text) from public, anon, authenticated;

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

-- ------------------------------------------------------------ inline copies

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

-- A held photo can't become the key photo.
create or replace function public.tg_dog_key_not_held() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if public.is_service() or new.primary_photo_id is null then return new; end if;
  if tg_op = 'UPDATE' and new.primary_photo_id is not distinct from old.primary_photo_id then return new; end if;
  if exists (select 1 from photo_holds where photo_id = new.primary_photo_id) then
    raise exception 'photo is waiting for review and cannot be the key photo' using errcode = 'P0451';
  end if;
  return new;
end $$;
create trigger dogs_key_not_held before insert or update of primary_photo_id on public.dogs
  for each row execute function public.tg_dog_key_not_held();

-- Pins (0100) plus one exception: a hold clears someone else's thumbnail. Only a
-- SECURITY DEFINER function gets that far for another person's pin (pins_update needs
-- owns_dog), and the only change let through is the thumbnail going to null.
create or replace function public.tg_pin() returns trigger
language plpgsql security definer set search_path = public as $$
declare d public.dogs;
begin
  select * into d from public.dogs where id = new.dog_id;
  if not public.is_service() then
    if d.id is null or d.registered_by is distinct from auth.uid() then
      if tg_op = 'UPDATE' and new.thumb is null
         and (new.dog_id, new.cell, new.seen_at, new.kind, new.name)
             is not distinct from (old.dog_id, old.cell, old.seen_at, old.kind, old.name) then
        return new;
      end if;
      raise exception 'not your dog' using errcode = '42501';
    end if;
  end if;
  if d.status <> 'active' or d.kind is null or d.registered_by is null then
    raise exception 'dog cannot have a pin' using errcode = '23514';
  end if;
  new.kind := d.kind;
  new.name := d.name;
  if not public.is_service() then
    if tg_op = 'INSERT' or new.cell <> old.cell or new.seen_at <> old.seen_at then
      new.seen_at := now();
    end if;
  end if;
  return new;
end $$;

-- ------------------------------------------------------------ reports

-- Trusted reviewers: one report from them holds a photo at once. Service-only
-- (`photo_review trust <uid>`); an admin JWT counts too.
create table public.trusted_reviewers (
  uid      uuid primary key references auth.users (id) on delete cascade,
  added_at timestamptz not null default now()
);
alter table public.trusted_reviewers enable row level security;

alter table public.reports add column photo_id text check (char_length(photo_id) <= 128);
alter table public.reports drop constraint reports_target_type_check;
alter table public.reports add constraint reports_target_type_check
  check (target_type in ('comment', 'dog', 'photo'));
alter table public.reports drop constraint reports_reason_check;
alter table public.reports add constraint reports_reason_check
  check (reason in ('spam', 'harassment', 'hate', 'unsafe-advice', 'personal-info', 'sexual', 'other'));
alter table public.reports add constraint photo_target check (target_type <> 'photo' or photo_id is not null);
create index reports_open_photo on public.reports (photo_id) where handled_at is null and photo_id is not null;
grant insert (photo_id) on public.reports to authenticated;

-- 0100's guard, plus: a photo report names a photo of that dog; a dog reported as sexual
-- reports its key photo.
create or replace function public.tg_report() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if public.is_service() then return new; end if;
  new.reporter_id := auth.uid();
  new.created_at := now();
  new.expire_at := now() + interval '358 days';
  new.handled_at := null;
  if not exists (select 1 from public.dogs where id = new.dog_id) then
    raise exception 'no such dog' using errcode = '23503';
  end if;
  if new.target_type = 'dog' and new.reason = 'sexual' then
    new.photo_id := (select primary_photo_id from public.dogs where id = new.dog_id);
  elsif new.target_type <> 'photo' then
    new.photo_id := null;
  end if;
  if new.photo_id is not null
     and not exists (select 1 from public.dog_photos where id = new.photo_id and dog_id = new.dog_id) then
    if new.target_type = 'photo' then
      raise exception 'no such photo' using errcode = '23503';
    end if;
    new.photo_id := null;  -- a key photo id from before the move to Supabase
  end if;
  perform public.over_daily_cap(
    (select count(*) from public.reports where reporter_id = auth.uid() and created_at > now() - interval '1 day'),
    30, 'reports');
  return new;
end $$;

create or replace function public.tg_report_hold() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.photo_id is null or new.handled_at is not null then return null; end if;
  if public.is_admin() or exists (select 1 from trusted_reviewers where uid = new.reporter_id) then
    perform public.hold_photo(new.photo_id, 'reviewer');
  elsif (select count(distinct reporter_id) from reports
          where photo_id = new.photo_id and handled_at is null)
        >= (select value from app_limits where key = 'photo_report_hide_at') then
    perform public.hold_photo(new.photo_id, 'reports');
  end if;
  return null;
end $$;
create trigger reports_hold after insert on public.reports
  for each row execute function public.tg_report_hold();
