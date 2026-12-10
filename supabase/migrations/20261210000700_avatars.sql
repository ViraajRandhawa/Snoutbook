-- Profile photos for accounts (sb31 item 5).
--
-- Like dog photos since ADR-0052, only the AI service writes them: the app sends the
-- square JPEG to berry (`PUT /v1/me/avatar`), which runs the explicit-photo filter and
-- stores a clean one in the public `avatars` bucket as `<uid>/<random>.jpg`, then sets
-- `profiles.avatar_path`. A borderline or explicit one is refused, never stored. The
-- app reads the path and builds the public URL; it can't write the path or the bucket.
-- Independent of ..._photo_safety_enforce.sql (0600): apply in either order.

alter table public.profiles add column avatar_path text
  check (avatar_path is null or avatar_path ~ '^[0-9a-f-]{36}/[0-9a-f]{32}\.jpg$');

-- authenticated already reads every profile column; its insert/update grants stay
-- (id, display_name). Visitors read the name of anyone with a dog, and now the photo.
grant select (avatar_path) on public.profiles to anon;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('avatars', 'avatars', true, 204800, array['image/jpeg'])
on conflict (id) do update set public = excluded.public, file_size_limit = excluded.file_size_limit,
                               allowed_mime_types = excluded.allowed_mime_types;
-- No storage.objects policies: the service role writes, and a public bucket's objects
-- are served without one. Clients can't insert, update or delete there.

-- Every filter check of a profile photo, kept or not: the daily cap counts them.
create table public.avatar_checks (
  id         bigint generated always as identity primary key,
  uid        uuid not null references auth.users (id) on delete cascade,
  verdict    text not null check (verdict in ('ok', 'held', 'rejected')),
  score      real,
  model_id   text,
  created_at timestamptz not null default now()
);
create index avatar_checks_uid on public.avatar_checks (uid, created_at);
alter table public.avatar_checks enable row level security;
insert into public.app_limits (key, value) values ('avatar_uploads_per_day', 10)
on conflict (key) do nothing;

-- Null when the service may store a new profile photo for p_uid now, else why not.
create or replace function public.avatar_upload_check(p_uid uuid) returns text
language plpgsql stable security definer set search_path = public as $$
begin
  if p_uid is null or not exists (select 1 from profiles where id = p_uid) then
    return 'no-profile';
  end if;
  if (select count(*) from avatar_checks where uid = p_uid and created_at > now() - interval '1 day')
     >= (select value from app_limits where key = 'avatar_uploads_per_day') then
    return 'daily-cap';
  end if;
  if public.storage_bytes_used() >= (select value from app_limits where key = 'storage_cap_bytes') then
    return 'storage-cap';
  end if;
  return null;
end $$;
revoke all on function public.avatar_upload_check(uuid) from public, anon, authenticated;

-- Reports: a profile photo is reported where it was seen, on a dog's page, so the report
-- keeps its dog_id; its author is that dog's registrant (whatever the app sent). The
-- reports a photo report needs to hide it (photo_report_hide_at), or one from an admin or
-- trusted reviewer, take the photo off the profile; the object stays until the service
-- sweeps it.
alter table public.reports drop constraint reports_target_type_check;
alter table public.reports add constraint reports_target_type_check
  check (target_type in ('comment', 'dog', 'photo', 'avatar'));

-- 0500's guard, plus the avatar line.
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
  if new.target_type = 'avatar' then
    new.author_id := (select registered_by from public.dogs where id = new.dog_id);
    new.body_snapshot := coalesce((select avatar_path from public.profiles where id = new.author_id), '');
    if new.body_snapshot = '' then
      raise exception 'no such photo' using errcode = '23503';
    end if;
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

create or replace function public.tg_report_avatar() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.target_type <> 'avatar' or new.handled_at is not null then return null; end if;
  if public.is_admin() or exists (select 1 from trusted_reviewers where uid = new.reporter_id)
     or (select count(distinct reporter_id) from reports
          where target_type = 'avatar' and author_id = new.author_id
            and body_snapshot = new.body_snapshot and handled_at is null)
        >= (select value from app_limits where key = 'photo_report_hide_at') then
    update profiles set avatar_path = null
     where id = new.author_id and avatar_path = new.body_snapshot;
  end if;
  return null;
end $$;
create trigger reports_avatar after insert on public.reports
  for each row execute function public.tg_report_avatar();
