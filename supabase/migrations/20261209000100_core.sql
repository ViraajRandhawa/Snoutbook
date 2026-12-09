-- Snoutbook on Supabase, part 1: tables, constraints, triggers, read policies.
--
-- Ported from firestore.rules (build/round7 4fdab4a) and docs/02-architecture/data-model.md.
-- Model (review/supabase-plan.md § 2):
--   * Reads are row-level security policies.
--   * Simple owner-only writes (profile, consent, blocks, comments, reports, push devices,
--     dog edits, photo framing) are direct writes, limited by column grants, CHECK
--     constraints and BEFORE triggers that stamp server times and refuse what the rules refused.
--   * Writes that touched several documents in one Firestore batch are SQL functions
--     (20261209000200_rpc.sql), so they stay atomic.
--   * Tables only the AI service writes get no client grants at all; the service uses
--     the service role, which bypasses RLS (the Admin SDK's role in Firebase).
-- Ids: dogs, photos, comments, reports and scans keep Firestore-style text ids (the app
-- picks them; FAISS and links keep working). People are auth.users uuids; the uid they
-- had in Firebase is profiles.legacy_uid, used once by the migration.
-- "Deleted account" is NULL here (Firestore used ''), so foreign keys can do the work.

create extension if not exists pgcrypto with schema extensions;

-- ---------------------------------------------------------------- helpers

-- True when the caller's JWT carries app_metadata.admin = true (the Firebase custom claim
-- `admin`). Only the service role can set app_metadata.
create or replace function public.is_admin() returns boolean
language sql stable as $$
  select coalesce((auth.jwt() -> 'app_metadata' ->> 'admin')::boolean, false)
$$;

-- The service (AI service, jobs, migration): triggers let it do what clients may not.
-- Decided by the request's JWT role when there is one (PostgREST, and the tests), else by
-- the login: a direct database connection is the service, PostgREST's `authenticator`
-- login without a JWT is not. Deliberately not current_user, which is the owner inside
-- every SECURITY DEFINER function and would make every RPC "the service".
create or replace function public.is_service() returns boolean
language sql stable as $$
  select case
    when nullif(current_setting('request.jwt.claims', true), '') is not null
      then coalesce(current_setting('request.jwt.claims', true)::jsonb ->> 'role', '') = 'service_role'
    else session_user::text <> 'authenticator'
  end
$$;

-- A 0..1 number.
create or replace function public.is_frac(v jsonb) returns boolean
language sql immutable as $$
  select jsonb_typeof(v) = 'number' and (v::text)::numeric between 0 and 1
$$;

-- {x,y,w,h} fractions with w,h > 0 (keyPhotoCrop, photo crop). Shape only (security.md).
create or replace function public.is_frame(f jsonb) returns boolean
language sql immutable as $$
  select f is null or (
    jsonb_typeof(f) = 'object'
    and (select array_agg(k order by k) from jsonb_object_keys(f) k) = array['h','w','x','y']
    and public.is_frac(f->'x') and public.is_frac(f->'y')
    and public.is_frac(f->'w') and public.is_frac(f->'h')
    and (f->>'w')::numeric > 0 and (f->>'h')::numeric > 0)
$$;

create or replace function public.is_focus(f jsonb) returns boolean
language sql immutable as $$
  select f is null or (
    jsonb_typeof(f) = 'object'
    and (select array_agg(k order by k) from jsonb_object_keys(f) k) = array['x','y']
    and public.is_frac(f->'x') and public.is_frac(f->'y'))
$$;

create or replace function public.is_geohash(s text, lens int[]) returns boolean
language sql immutable as $$
  select s ~ '^[0-9b-hjkmnp-z]+$' and length(s) = any(lens)
$$;

-- placeEvidence: {source, geohash-5}, the clue that lost a conflict (ADR-0047).
create or replace function public.is_evidence(e jsonb) returns boolean
language sql immutable as $$
  select e is null or (
    jsonb_typeof(e) = 'object'
    and (select array_agg(k order by k) from jsonb_object_keys(e) k) = array['geohash','source']
    and e->>'source' in ('here', 'photo', 'pinned', 'typed', 'upload')
    and public.is_geohash(e->>'geohash', array[5]))
$$;


-- ISO week in India time, e.g. 2026-W47 (the pack board's weekKey).
create or replace function public.india_week(t timestamptz default now()) returns text
language sql stable as $$
  select to_char(t at time zone 'Asia/Kolkata', 'IYYY-"W"IW')
$$;

-- Per-person daily caps (abuse guards; the Firestore rules had none for these, sb23 asked
-- for caps). Counted from the table itself so nobody can reset them.
create or replace function public.over_daily_cap(n bigint, cap int, what text) returns void
language plpgsql as $$
begin
  if n >= cap then
    raise exception 'daily limit reached for %', what using errcode = 'P0429';
  end if;
end $$;

-- ---------------------------------------------------------------- people

create table public.profiles (
  id           uuid primary key references auth.users (id) on delete cascade,
  display_name text not null check (char_length(display_name) between 1 and 40),
  created_at   timestamptz not null default now(),
  legacy_uid   text unique
);

create table public.consents (
  user_id            uuid primary key default auth.uid() references auth.users (id) on delete cascade,
  adult_confirmed_at timestamptz not null default now()
);

create table public.blocks (
  user_id    uuid not null default auth.uid() references auth.users (id) on delete cascade,
  blocked_id uuid not null,
  created_at timestamptz not null default now(),
  primary key (user_id, blocked_id)
);

-- ---------------------------------------------------------------- dogs

create table public.dogs (
  id                text primary key check (char_length(id) between 1 and 128),
  name              text not null check (char_length(name) between 1 and 40),
  status            text not null default 'active' check (status in ('active', 'archived', 'deleted')),
  sex               text not null check (sex in ('male', 'female', 'unknown')),
  age_band          text not null check (age_band in ('puppy', 'adult', 'senior', 'unknown')),
  ear_notch         text not null check (ear_notch in ('yes', 'no', 'unsure')),
  collar            text check (collar in ('yes', 'no', 'unsure')),
  temperament_tags  text[] check (cardinality(temperament_tags) <= 6 and temperament_tags <@
                      array['friendly','shy','playful','food-loving','keeps-distance','avoid']),
  notes             text check (char_length(notes) <= 280),
  area_label        text check (char_length(area_label) <= 60),
  city              text check (char_length(city) <= 60),
  home_source       text check (home_source in ('area', 'pin', 'here', 'checked')),
  place_source      text check (place_source in ('here', 'photo', 'pinned', 'typed', 'upload', 'conflict')),
  place_confidence  text,
  place_evidence    jsonb,
  -- approxLocation.geohash: exactly 5 characters (~4.9 km). The privacy promise (ADR-0008).
  approx_geohash    text check (public.is_geohash(approx_geohash, array[5])),
  breed_label       text check (char_length(breed_label) <= 40),
  breed_estimate    jsonb,                       -- AI service only (no client grant)
  kind              text check (kind in ('street', 'pet')),
  -- Hero thumbnail, inline (<= 512 px, ~38 KB). Full photos live in Storage.
  photo_base64      text check (char_length(photo_base64) <= 200000),
  nose_print_status text check (nose_print_status in ('captured', 'skipped')),
  primary_photo_id  text check (char_length(primary_photo_id) <= 128),
  key_photo_crop    jsonb check (public.is_frame(key_photo_crop)),
  key_photo_focus   jsonb check (public.is_focus(key_photo_focus)),
  registered_by     uuid references auth.users (id) on delete set null,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  archived_at       timestamptz,
  deleted_at        timestamptz,                 -- service only, held deletes (ADR-0030)
  purge_held_at     timestamptz,
  deleted_by        uuid,
  -- placeSource and placeConfidence together or not at all, and the confidence is the
  -- one its source always has (ADR-0047).
  constraint place_pair check ((place_source is null) = (place_confidence is null)),
  constraint place_conf check (place_source is null or place_confidence =
    case place_source when 'here' then 'high' when 'photo' then 'high' when 'pinned' then 'high'
                      when 'typed' then 'medium' else 'low' end),
  constraint place_evidence_shape check (public.is_evidence(place_evidence))
);
create index dogs_registered_by on public.dogs (registered_by);
create index dogs_status on public.dogs (status);
create index dogs_geohash on public.dogs (approx_geohash) where status = 'active';
create index dogs_updated_at on public.dogs (updated_at);

create table public.dog_photos (
  id                 text primary key check (char_length(id) between 1 and 128),
  dog_id             text not null references public.dogs (id) on delete cascade,
  type               text not null check (type in ('body', 'face', 'nose')),
  -- dog-photos bucket object name: <dogId>/<photoId>.jpg
  storage_path       text not null check (char_length(storage_path) <= 256),
  uploaded_by        uuid references auth.users (id) on delete set null,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  crop               jsonb check (public.is_frame(crop)),
  embedding          real[],                    -- AI service only
  embedding_model_id text,
  quality            jsonb
);
create index dog_photos_dog on public.dog_photos (dog_id);
create index dog_photos_updated_at on public.dog_photos (updated_at);

-- mapPins (ADR-0023): what the dog map shows, nothing else. No user id, no coordinates.
create table public.map_pins (
  dog_id  text primary key references public.dogs (id) on delete cascade,
  cell    text not null,
  kind    text not null check (kind in ('street', 'pet')),
  name    text not null,
  thumb   text check (char_length(thumb) <= 12000),
  seen_at timestamptz not null default now(),
  -- 8 characters for both kinds; older builds' 7 (street) / 6 (pet) still accepted.
  constraint pin_cell check (public.is_geohash(cell, array[8])
                              or (kind = 'street' and public.is_geohash(cell, array[7]))
                              or (kind = 'pet' and public.is_geohash(cell, array[6])))
);
create index map_pins_cell on public.map_pins (cell text_pattern_ops);

-- ---------------------------------------------------------------- comments, reports

create table public.comments (
  id          text primary key default replace(gen_random_uuid()::text, '-', ''),
  dog_id      text not null references public.dogs (id) on delete cascade,
  body        text not null check (char_length(body) <= 500),
  author_id   uuid default auth.uid() references auth.users (id) on delete set null,
  author_name text not null check (char_length(author_name) between 1 and 60),
  created_at  timestamptz not null default now(),
  deleted_at  timestamptz,
  constraint live_body check (deleted_at is not null or char_length(btrim(body)) >= 1),
  constraint tomb_body check (deleted_at is null or body = '')
);
create index comments_dog on public.comments (dog_id, created_at);
create index comments_author on public.comments (author_id);

-- Write-only drop box. No client ever reads a report (a reported person must never learn
-- who reported them). reporter_id / author_id are plain uuids (no FK): an open report
-- keeps them after the account goes; account_leftovers clears them once it is handled.
create table public.reports (
  id             text primary key default replace(gen_random_uuid()::text, '-', ''),
  target_type    text not null check (target_type in ('comment', 'dog')),
  dog_id         text not null,
  comment_id     text check (char_length(comment_id) <= 128),
  author_id      uuid,
  body_snapshot  text not null check (char_length(body_snapshot) <= 1000),
  reason         text not null check (reason in ('spam', 'harassment', 'hate', 'unsafe-advice', 'personal-info', 'other')),
  reporter_id    uuid default auth.uid(),
  created_at     timestamptz not null default now(),
  -- The privacy policy keeps reports up to a year: deleted 358 days after creation.
  expire_at      timestamptz not null default now() + interval '358 days',
  handled_at     timestamptz,
  constraint comment_target check ((target_type = 'comment') = (comment_id is not null))
);
create index reports_created on public.reports (created_at);
create index reports_open on public.reports (dog_id) where handled_at is null;

create table public.report_alerts (
  report_id text primary key,
  sent_at   timestamptz not null default now(),
  expire_at timestamptz not null default now() + interval '30 days'
);

-- ---------------------------------------------------------------- scans, board, meets

create table public.scans (
  id             text primary key,
  scanned_by     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  created_at     timestamptz not null default now(),
  photo_path     text,
  outcome        text check (outcome in ('match','uncertain_confirmed','uncertain_none','weak_shown','no_match','registered_new','rejected','error')),
  matched_dog_id text,
  candidates     jsonb,
  band           text check (band in ('high', 'mid', 'low'))
);
create index scans_by on public.scans (scanned_by, created_at desc);

create table public.scores (
  uid             uuid primary key references auth.users (id) on delete cascade,
  points          int not null default 0,
  met             int not null default 0,
  added           int not null default 0,
  week_key        text,
  week_points     int not null default 0,
  week_met        int not null default 0,
  week_added      int not null default 0,
  name            text,
  had_hidden_name boolean,
  add_day         text,
  add_day_count   int not null default 0,
  updated_at      timestamptz not null default now()
);
create index scores_week_points on public.scores (week_key, week_points desc);
create index scores_week_met on public.scores (week_key, week_met desc);
create index scores_week_added on public.scores (week_key, week_added desc);
create index scores_points on public.scores (points desc);

create table public.dog_scores (
  dog_id     text primary key references public.dogs (id) on delete cascade,
  scans      int not null default 0,
  week_key   text,
  week_scans int not null default 0,
  name       text,
  kind       text,
  updated_at timestamptz not null default now()
);
create index dog_scores_week on public.dog_scores (week_key, week_scans desc);
create index dog_scores_all on public.dog_scores (scans desc);

create table public.dog_scan_days (
  dog_id  text not null,
  uid     uuid not null,
  day     text not null,
  week    text not null,
  at      timestamptz not null default now(),
  scan_id text,
  prev    jsonb,
  primary key (dog_id, uid)
);

create table public.meets (
  uid    uuid not null references auth.users (id) on delete cascade,
  dog_id text not null references public.dogs (id) on delete cascade,
  at     timestamptz not null default now(),
  week   text,
  first  boolean not null default false,
  scan_id text,
  primary key (uid, dog_id)
);

create table public.adds (
  dog_id  text primary key references public.dogs (id) on delete cascade,
  uid     uuid not null references auth.users (id) on delete cascade,
  at      timestamptz not null default now(),
  week    text,
  day     text,
  counted boolean not null default true
);
create index adds_uid on public.adds (uid);

create table public.pending_meets (
  uid     uuid primary key references auth.users (id) on delete cascade,
  dog_ids text[] not null default '{}',
  at      timestamptz not null default now(),
  scan_id text
);

-- ---------------------------------------------------------------- scan quiz (ADR-0036/38/44)

create table public.scan_receipts (
  scan_id          text primary key,
  uid              uuid not null references auth.users (id) on delete cascade,
  rows             jsonb not null default '{}',
  area             jsonb,
  mode             text,
  breed_top3       jsonb,
  pipeline_version text,
  crop_sha256      text,
  top_dog_id       text,
  top_score        double precision,
  model_id         text,
  created_at       timestamptz not null default now(),
  expire_at        timestamptz not null default now() + interval '24 hours'
);
create index scan_receipts_expire on public.scan_receipts (expire_at);

create table public.scan_confirmations (
  scan_id       text primary key,
  dog_id        text,
  confirmer_uid uuid references auth.users (id) on delete cascade,
  owner_uid     uuid,
  answer        text not null check (answer in ('yes', 'no', 'none')),
  status        text not null check (status in ('pending', 'approved', 'rejected')),
  crop          bytea check (octet_length(crop) <= 150000),
  scan          jsonb not null,
  pick          jsonb,
  training_ok   boolean,
  new_dog_id    text,
  created_at    timestamptz not null default now(),
  reviewed_by   text,
  reviewed_at   timestamptz,
  learned       jsonb
);
create index conf_by_dog on public.scan_confirmations (confirmer_uid, dog_id);
create index conf_status_created on public.scan_confirmations (status, created_at);
create index conf_dog on public.scan_confirmations (dog_id);

create table public.confirm_quota (
  uid   uuid primary key references auth.users (id) on delete cascade,
  day   int not null,
  count int not null check (count between 0 and 20),
  last  text
);

-- ---------------------------------------------------------------- push (APNs; review/supabase-plan.md § 4)

-- One row per device token. Replaces pushTokens/{uid}.tokens (<= 10 per person).
create table public.push_devices (
  token       text primary key check (char_length(token) between 8 and 4096),
  user_id     uuid not null default auth.uid() references auth.users (id) on delete cascade,
  platform    text not null check (platform in ('ios', 'android')),
  dog_scanned boolean not null default true,
  updated_at  timestamptz not null default now()
);
create index push_devices_user on public.push_devices (user_id);

-- Replaces the FCM topics nearNew_<gh5> / nearSeen_<gh5>: the cells (geohash-5, never
-- finer) a device asked to hear about. <= 9 cells per kind per device.
create table public.push_cells (
  token text not null references public.push_devices (token) on delete cascade,
  kind  text not null check (kind in ('nearNew', 'nearSeen')),
  cell  text not null check (public.is_geohash(cell, array[5])),
  primary key (token, kind, cell)
);
create index push_cells_cell on public.push_cells (kind, cell);

create table public.push_limits (
  key text primary key,
  day text not null,
  at  timestamptz not null default now(),
  n   int not null default 1
);

create table public.breeds (
  id   text primary key,
  data jsonb not null
);

-- ---------------------------------------------------------------- triggers

-- Server time on every insert, never the phone's (the rules' `== request.time`).
create or replace function public.tg_stamp_created() returns trigger
language plpgsql as $$
begin
  if not public.is_service() then
    new.created_at := now();
  end if;
  return new;
end $$;

create trigger profiles_created before insert on public.profiles for each row execute function public.tg_stamp_created();
create trigger blocks_created before insert on public.blocks for each row execute function public.tg_stamp_created();
create trigger comments_created before insert on public.comments for each row execute function public.tg_stamp_created();
create trigger scans_created before insert on public.scans for each row execute function public.tg_stamp_created();

create or replace function public.tg_consent() returns trigger
language plpgsql as $$
begin
  if not public.is_service() then new.adult_confirmed_at := now(); end if;
  return new;
end $$;
create trigger consents_stamp before insert on public.consents for each row execute function public.tg_consent();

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
  perform public.over_daily_cap(
    (select count(*) from public.reports where reporter_id = auth.uid() and created_at > now() - interval '1 day'),
    30, 'reports');
  return new;
end $$;
create trigger reports_guard before insert on public.reports for each row execute function public.tg_report();

-- Dogs: server keeps the bookkeeping instead of refusing it.
--  * updated_at = now(); archived_at stamped on archive, cleared on restore, frozen while archived.
--  * 'deleted' and the held-delete fields are the service's alone.
--  * A move of the place drops evidence that was about the old place (ADR-0047).
create or replace function public.tg_dog_update() returns trigger
language plpgsql as $$
begin
  if public.is_service() then
    new.updated_at := coalesce(new.updated_at, now());
    return new;
  end if;
  if new.status = 'deleted' or old.status = 'deleted' then
    raise exception 'only the service deletes dogs' using errcode = '42501';
  end if;
  new.updated_at := now();
  if new.status = 'active' then
    new.archived_at := null;
  elsif old.status = 'active' then
    new.archived_at := now();
  else
    new.archived_at := old.archived_at;
  end if;
  if new.place_evidence is not null
     and new.approx_geohash is distinct from old.approx_geohash
     and new.place_evidence = old.place_evidence then
    new.place_evidence := null;
  end if;
  return new;
end $$;
create trigger dogs_update before update on public.dogs for each row execute function public.tg_dog_update();

-- The map pin follows its dog (the rules' pinInStep, done by the server): it goes when the
-- dog stops being active, changes kind or loses its registrant; a rename renames it.
create or replace function public.tg_dog_pin() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status <> 'active' or new.kind is distinct from old.kind or new.kind is null
     or new.registered_by is null then
    delete from public.map_pins where dog_id = new.id;
  elsif new.name <> old.name then
    update public.map_pins set name = new.name where dog_id = new.id;
  end if;
  return null;
end $$;
create trigger dogs_pin after update on public.dogs for each row execute function public.tg_dog_pin();

-- Pins copy kind and name from the dog and exist only for an active dog with a kind and a
-- registrant. seen_at is the server's time when the pin is placed or moved; a name or
-- thumbnail change keeps it.
create or replace function public.tg_pin() returns trigger
language plpgsql security definer set search_path = public as $$
declare d public.dogs;
begin
  select * into d from public.dogs where id = new.dog_id;
  if not public.is_service() then
    if d.id is null or d.registered_by is distinct from auth.uid() then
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
create trigger pins_guard before insert or update on public.map_pins for each row execute function public.tg_pin();

-- Comments: only on an active dog; author is the caller; capped per day. Updates are the
-- author's tombstone only (no edits, ADR-0021). Account deletion clears body and name.
create or replace function public.tg_comment_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if public.is_service() then return new; end if;
  new.author_id := auth.uid();
  new.deleted_at := null;
  if not exists (select 1 from public.dogs where id = new.dog_id and status = 'active') then
    raise exception 'dog is not active' using errcode = '23514';
  end if;
  perform public.over_daily_cap(
    (select count(*) from public.comments where author_id = auth.uid() and created_at > now() - interval '1 day'),
    100, 'comments');
  return new;
end $$;
create trigger comments_insert before insert on public.comments for each row execute function public.tg_comment_insert();

create or replace function public.tg_comment_update() returns trigger
language plpgsql as $$
begin
  if new.author_id is null and old.author_id is not null then
    -- account deletion (FK set null): text and name go, the row stays for report trails
    new.body := '';
    new.author_name := 'a neighbor';
    new.deleted_at := coalesce(old.deleted_at, now());
    return new;
  end if;
  if public.is_service() then return new; end if;
  -- the author's tombstone, once
  if old.deleted_at is not null or new.body <> '' or new.author_name <> old.author_name
     or new.dog_id <> old.dog_id or new.created_at <> old.created_at then
    raise exception 'comments cannot be edited' using errcode = '42501';
  end if;
  new.deleted_at := now();
  return new;
end $$;
create trigger comments_update before update on public.comments for each row execute function public.tg_comment_update();

-- Photos: only the crop changes after the fact (registrant), plus the service's fields.
create or replace function public.tg_photo_update() returns trigger
language plpgsql as $$
begin
  new.updated_at := now();
  if public.is_service() then return new; end if;
  if new.uploaded_by is null and old.uploaded_by is not null then return new; end if; -- account deletion
  if (new.dog_id, new.type, new.storage_path, new.created_at)
     is distinct from (old.dog_id, old.type, old.storage_path, old.created_at) then
    raise exception 'only the frame of a photo can change' using errcode = '42501';
  end if;
  return new;
end $$;
create trigger photos_update before update on public.dog_photos for each row execute function public.tg_photo_update();

-- Push devices: <= 10 per person (as pushTokens.tokens), server time, cells <= 9 per kind.
create or replace function public.tg_push_device() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.updated_at := now();
  if public.is_service() then return new; end if;
  new.user_id := auth.uid();
  if tg_op = 'INSERT' and (select count(*) from public.push_devices where user_id = auth.uid()) >= 10 then
    raise exception 'too many devices' using errcode = 'P0429';
  end if;
  return new;
end $$;
create trigger push_devices_guard before insert or update on public.push_devices for each row execute function public.tg_push_device();

create or replace function public.tg_push_cell() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if public.is_service() then return new; end if;
  if (select count(*) from public.push_cells where token = new.token and kind = new.kind) >= 9 then
    raise exception 'too many cells' using errcode = 'P0429';
  end if;
  return new;
end $$;
create trigger push_cells_guard before insert on public.push_cells for each row execute function public.tg_push_cell();

-- ---------------------------------------------------------------- grants and policies

alter table public.profiles           enable row level security;
alter table public.consents           enable row level security;
alter table public.blocks             enable row level security;
alter table public.dogs               enable row level security;
alter table public.dog_photos         enable row level security;
alter table public.map_pins           enable row level security;
alter table public.comments           enable row level security;
alter table public.reports            enable row level security;
alter table public.report_alerts      enable row level security;
alter table public.scans              enable row level security;
alter table public.scores             enable row level security;
alter table public.dog_scores         enable row level security;
alter table public.dog_scan_days      enable row level security;
alter table public.meets              enable row level security;
alter table public.adds               enable row level security;
alter table public.pending_meets      enable row level security;
alter table public.scan_receipts      enable row level security;
alter table public.scan_confirmations enable row level security;
alter table public.confirm_quota      enable row level security;
alter table public.push_devices       enable row level security;
alter table public.push_cells         enable row level security;
alter table public.push_limits        enable row level security;
alter table public.breeds             enable row level security;

-- Start from nothing: Supabase grants everything on public to anon/authenticated by default.
revoke all on all tables in schema public from anon, authenticated;
revoke all on all functions in schema public from anon, authenticated, public;
alter default privileges in schema public revoke all on tables from anon, authenticated;
alter default privileges in schema public revoke all on functions from anon, authenticated, public;
grant usage on schema public to anon, authenticated;
grant execute on function public.is_admin(), public.is_service(), public.is_frac(jsonb), public.is_frame(jsonb),
  public.is_focus(jsonb), public.is_evidence(jsonb), public.is_geohash(text, int[]), public.india_week(timestamptz),
  public.over_daily_cap(bigint, int, text) to anon, authenticated;

-- Who may see a dog (ADR-0030): an active dog, anyone (public, ADR-0012); an archived dog,
-- only its registrant; a deleted one, nobody.
create or replace function public.dog_visible(p_dog text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.dogs d where d.id = p_dog
                 and (d.status = 'active' or (d.registered_by = auth.uid() and d.status <> 'deleted')))
$$;
create or replace function public.owns_dog(p_dog text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.dogs d where d.id = p_dog and d.registered_by = auth.uid()
                 and auth.uid() is not null)
$$;
grant execute on function public.dog_visible(text), public.owns_dog(text) to anon, authenticated;

-- profiles: readable by anyone signed in (attribution); the owner writes their own name.
grant select on public.profiles to authenticated;
grant insert (id, display_name) on public.profiles to authenticated;
grant update (display_name) on public.profiles to authenticated;
grant delete on public.profiles to authenticated;
create policy profiles_read on public.profiles for select to authenticated using (true);
create policy profiles_insert on public.profiles for insert to authenticated with check (id = auth.uid());
create policy profiles_update on public.profiles for update to authenticated using (id = auth.uid()) with check (id = auth.uid());
create policy profiles_delete on public.profiles for delete to authenticated using (id = auth.uid());

-- consents: owner only; created once, never updated.
grant select, delete on public.consents to authenticated;
grant insert (user_id) on public.consents to authenticated;
create policy consents_own on public.consents for select to authenticated using (user_id = auth.uid());
create policy consents_insert on public.consents for insert to authenticated with check (user_id = auth.uid());
create policy consents_delete on public.consents for delete to authenticated using (user_id = auth.uid());

-- blocks: the owner's own mute list.
grant select, delete on public.blocks to authenticated;
grant insert (user_id, blocked_id) on public.blocks to authenticated;
create policy blocks_own on public.blocks for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- dogs: public read as above. Created only by register_dog(); edited by the registrant,
-- column by column (breed_estimate, registered_by, created_at and the held-delete fields
-- have no client grant).
grant select on public.dogs to anon, authenticated;
grant update (name, status, sex, age_band, ear_notch, collar, temperament_tags, notes, area_label,
              city, home_source, place_source, place_confidence, place_evidence, approx_geohash,
              breed_label, kind, photo_base64, nose_print_status, primary_photo_id,
              key_photo_crop, key_photo_focus) on public.dogs to authenticated;
create policy dogs_read on public.dogs for select to anon, authenticated
  using (status = 'active' or (registered_by = auth.uid() and status <> 'deleted'));
create policy dogs_update on public.dogs for update to authenticated
  using (registered_by = auth.uid() and status <> 'deleted')
  with check (registered_by = auth.uid() and status in ('active', 'archived'));

-- photos: readable where the dog is; created by register_dog()/add_dog_photo(); the
-- registrant may change the frame or delete one.
grant select on public.dog_photos to anon, authenticated;
grant update (crop) on public.dog_photos to authenticated;
grant delete on public.dog_photos to authenticated;
create policy photos_read on public.dog_photos for select to anon, authenticated using (public.dog_visible(dog_id));
create policy photos_update on public.dog_photos for update to authenticated
  using (public.owns_dog(dog_id)) with check (public.owns_dog(dog_id));
create policy photos_delete on public.dog_photos for delete to authenticated using (public.owns_dog(dog_id));

-- map pins: signed-in reads go through map_pins_between() (<= 200 a query, as the rules'
-- query limit); one pin by id is fine. The registrant places, moves and removes it.
grant select on public.map_pins to authenticated;
grant insert (dog_id, cell, thumb), update (cell, thumb, seen_at), delete on public.map_pins to authenticated;
create policy pins_read on public.map_pins for select to authenticated using (true);
create policy pins_insert on public.map_pins for insert to authenticated with check (public.owns_dog(dog_id));
create policy pins_update on public.map_pins for update to authenticated
  using (public.owns_dog(dog_id)) with check (public.owns_dog(dog_id));
create policy pins_delete on public.map_pins for delete to authenticated using (public.owns_dog(dog_id));

-- comments: signed-in readers on a visible dog; plus your own anywhere (account deletion).
grant select on public.comments to authenticated;
grant insert (id, dog_id, body, author_name) on public.comments to authenticated;
grant update (body) on public.comments to authenticated;
create policy comments_read on public.comments for select to authenticated
  using (public.dog_visible(dog_id) or author_id = auth.uid());
create policy comments_insert on public.comments for insert to authenticated with check (true);
create policy comments_tombstone on public.comments for update to authenticated
  using (author_id = auth.uid()) with check (author_id = auth.uid());

-- reports: insert only, never read.
grant insert (id, target_type, dog_id, comment_id, author_id, body_snapshot, reason) on public.reports to authenticated;
create policy reports_insert on public.reports for insert to authenticated with check (true);

-- scans: the owner's own.
grant select, delete on public.scans to authenticated;
grant insert (id, photo_path, outcome, matched_dog_id, candidates, band) on public.scans to authenticated;
grant update (photo_path, outcome, matched_dog_id, candidates, band) on public.scans to authenticated;
create policy scans_own on public.scans for all to authenticated
  using (scanned_by = auth.uid()) with check (scanned_by = auth.uid());

-- the boards: signed-in reads; a person may delete their own score.
grant select on public.scores, public.dog_scores to authenticated;
grant delete on public.scores to authenticated;
create policy scores_read on public.scores for select to authenticated using (true);
create policy scores_delete on public.scores for delete to authenticated using (uid = auth.uid());
create policy dog_scores_read on public.dog_scores for select to authenticated using (true);

-- meets, adds: readable and deletable by their person.
grant select, delete on public.meets, public.adds to authenticated;
create policy meets_own on public.meets for select to authenticated using (uid = auth.uid());
create policy meets_delete on public.meets for delete to authenticated using (uid = auth.uid());
create policy adds_own on public.adds for select to authenticated using (uid = auth.uid());
create policy adds_delete on public.adds for delete to authenticated using (uid = auth.uid());

-- pending meets: only deletable by its person.
grant delete on public.pending_meets to authenticated;
create policy pending_delete on public.pending_meets for delete to authenticated using (uid = auth.uid());

-- scan confirmations: your own, or all for an admin; written by submit_pick() etc.
grant select, delete on public.scan_confirmations to authenticated;
create policy conf_read on public.scan_confirmations for select to authenticated
  using (confirmer_uid = auth.uid() or public.is_admin());
create policy conf_delete on public.scan_confirmations for delete to authenticated
  using (confirmer_uid = auth.uid() or public.is_admin());

grant select, delete on public.confirm_quota to authenticated;
create policy quota_own on public.confirm_quota for select to authenticated using (uid = auth.uid());
create policy quota_delete on public.confirm_quota for delete to authenticated using (uid = auth.uid());

-- push: the owner's devices and their cells.
grant select, delete on public.push_devices to authenticated;
grant insert (token, platform, dog_scanned), update (platform, dog_scanned) on public.push_devices to authenticated;
create policy push_own on public.push_devices for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
grant select, insert, delete on public.push_cells to authenticated;
create policy cells_own on public.push_cells for all to authenticated
  using (exists (select 1 from public.push_devices d where d.token = push_cells.token and d.user_id = auth.uid()))
  with check (exists (select 1 from public.push_devices d where d.token = push_cells.token and d.user_id = auth.uid()));

-- breeds: public read.
grant select on public.breeds to anon, authenticated;
create policy breeds_read on public.breeds for select to anon, authenticated using (true);

-- report_alerts, dog_scan_days, push_limits, scan_receipts: no client policy, no grant.
