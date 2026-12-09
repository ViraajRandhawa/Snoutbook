-- Snoutbook on Supabase, part 5: what the AI service on berry needs (phase 2).
--
-- 1. change_log: the rows the service's index follows, in place of the Firestore
--    listeners (ADR-0032). Triggers note every change to dogs, photos, approved
--    answers and pins; the service reads the log from its last seq every few
--    seconds and reloads the rows named. A gap (seq pruned) means a full reload.
-- 2. The pack board (ADR-0031, ADR-0044) as functions, one transaction each, with
--    the same rules as ai-service/app/admin/scoreboard.py. Service only.

create table public.change_log (
  seq    bigint generated always as identity primary key,
  tbl    text not null,
  id     text not null,
  dog_id text,
  at     timestamptz not null default now()
);
alter table public.change_log enable row level security;

create or replace function public.tg_change_log() returns trigger
language plpgsql security definer set search_path = public as $$
declare r jsonb := to_jsonb(coalesce(new, old));
begin
  insert into change_log (tbl, id, dog_id) values (
    tg_table_name,
    case tg_table_name when 'scan_confirmations' then r->>'scan_id' when 'map_pins' then r->>'dog_id' else r->>'id' end,
    case tg_table_name when 'dogs' then r->>'id' else r->>'dog_id' end);
  return null;
end $$;

create trigger dogs_log after insert or update or delete on public.dogs
  for each row execute function public.tg_change_log();
create trigger photos_log after insert or update or delete on public.dog_photos
  for each row execute function public.tg_change_log();
create trigger conf_log after insert or update or delete on public.scan_confirmations
  for each row execute function public.tg_change_log();
create trigger pins_log after insert or update or delete on public.map_pins
  for each row execute function public.tg_change_log();

create index meets_dog on public.meets (dog_id);
create index dog_scan_days_week on public.dog_scan_days (dog_id, week);

-- ---------------------------------------------------------------- the board

create or replace function public.ist_day(t timestamptz default now()) returns text
language sql stable as $$ select to_char(t at time zone 'Asia/Kolkata', 'YYYY-MM-DD') $$;

-- A display name fit for the board: trimmed, and never a generated "Sunny Neighbour".
create or replace function public.real_name(n text) returns text
language sql immutable as $$
  with t as (select btrim(regexp_replace(coalesce(n, ''), '\s+', ' ', 'g')) as v)
  select case
    when v = '' or lower(v) in ('someone', 'a neighbour') then null
    when split_part(v, ' ', 1) = any (array['Sunny','Cosy','Kind','Happy','Gentle','Brave','Merry','Snug',
           'Warm','Cheery','Quiet','Sleepy','Lucky','Breezy','Toasty','Jolly'])
     and split_part(v, ' ', 2) = any (array['Neighbour','Friend','Pal','Buddy','Walker','Sidekick','Human',
           'Companion','Wanderer','Regular','Visitor','Local'])
     and split_part(v, ' ', 3) = '' then null
    else v end
  from t
$$;

-- bumped(): add to a person's score, starting a new week when the week turned,
-- and refresh the name from the profile.
create or replace function public._bump(p_uid uuid, p_points int, p_met int, p_added int) returns void
language plpgsql security definer set search_path = public as $$
declare
  wk text := india_week(now());
  nm text := (select real_name(display_name) from profiles where id = p_uid);
begin
  insert into scores as s (uid, points, met, added, week_key, week_points, week_met, week_added, name, updated_at)
  values (p_uid, p_points, p_met, p_added, wk, p_points, p_met, p_added, nm, now())
  on conflict (uid) do update set
    points = s.points + p_points, met = s.met + p_met, added = s.added + p_added,
    week_points = case when s.week_key = wk then s.week_points else 0 end + p_points,
    week_met    = case when s.week_key = wk then s.week_met    else 0 end + p_met,
    week_added  = case when s.week_key = wk then s.week_added  else 0 end + p_added,
    week_key = wk, name = nm, updated_at = now();
end $$;

-- unbumped(): take points back, from the week only if it is still that week.
create or replace function public._unbump(p_uid uuid, p_week text, p_points int, p_met int) returns void
language sql security definer set search_path = public as $$
  update scores set
    points = greatest(0, points - p_points), met = greatest(0, met - p_met),
    week_points = case when week_key = p_week then greatest(0, week_points - p_points) else week_points end,
    week_met    = case when week_key = p_week then greatest(0, week_met - p_met) else week_met end,
    updated_at = now()
  where uid = p_uid
$$;

-- record_meet: {dog_id, points, first} or null (own dog, or met before).
create or replace function public.board_record_meet(p_uid uuid, p_dog text, p_owner uuid, p_scan text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_first boolean; v_points int;
begin
  if p_uid is null or p_uid = p_owner then return null; end if;
  perform pg_advisory_xact_lock(hashtext('meet:' || p_dog));
  v_first := not exists (select 1 from meets where dog_id = p_dog);
  insert into meets (uid, dog_id, at, week, first, scan_id)
  values (p_uid, p_dog, now(), india_week(now()), v_first, p_scan)
  on conflict do nothing;
  if not found then return null; end if;
  v_points := 5 + case when v_first then 10 else 0 end;
  perform _bump(p_uid, v_points, 1, 0);
  if p_owner is not null then perform _bump(p_owner, 3, 0, 0); end if;
  return jsonb_build_object('dog_id', p_dog, 'points', v_points, 'first', v_first);
end $$;

-- record_add: the points an add earned (10, or 0 past 20 a day), null if counted before.
create or replace function public.board_record_add(p_uid uuid, p_dog text) returns int
language plpgsql security definer set search_path = public as $$
declare
  today text := ist_day();
  n int;
  counted boolean;
begin
  select case when add_day = today then add_day_count else 0 end into n from scores where uid = p_uid for update;
  n := coalesce(n, 0);
  counted := n < 20;
  insert into adds (dog_id, uid, at, week, day, counted)
  values (p_dog, p_uid, now(), india_week(now()), today, counted)
  on conflict do nothing;
  if not found then return null; end if;
  perform _bump(p_uid, case when counted then 10 else 0 end, 0, case when counted then 1 else 0 end);
  update scores set add_day = today, add_day_count = n + 1 where uid = p_uid;
  return case when counted then 10 else 0 end;
end $$;

create or replace function public.board_offer(p_uid uuid, p_dogs text[], p_scan text default null) returns void
language sql security definer set search_path = public as $$
  insert into pending_meets (uid, dog_ids, at, scan_id) values (p_uid, p_dogs, now(), p_scan)
  on conflict (uid) do update set dog_ids = excluded.dog_ids, at = excluded.at, scan_id = excluded.scan_id
$$;

create or replace function public.board_close_offer(p_uid uuid) returns void
language sql security definer set search_path = public as $$ delete from pending_meets where uid = p_uid $$;

-- find_offer: {scan_id} when an offer under ten minutes old covers the dog, else null.
create or replace function public.board_find_offer(p_uid uuid, p_dog text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('scan_id', scan_id) from pending_meets
   where uid = p_uid and at <= now() and now() - at <= interval '10 minutes'
     and (scan_id is not null or p_dog = any (dog_ids))
$$;

-- picked: the person's stored pick of this dog in this scan scored below `below`.
create or replace function public.board_picked(p_uid uuid, p_dog text, p_scan text, p_below float8) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select jsonb_typeof(scan->'score') = 'number' and (scan->>'score')::float8 < p_below
      from scan_confirmations
     where scan_id = p_scan and confirmer_uid = p_uid and dog_id = p_dog and answer = 'yes'
       and jsonb_typeof(pick) = 'object'), false)
$$;

-- area_picked: an area-quiz pick (no model, no score) of this dog in this scan.
create or replace function public.board_area_picked(p_uid uuid, p_dog text, p_scan text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from scan_confirmations
     where scan_id = p_scan and confirmer_uid = p_uid and dog_id = p_dog and answer = 'yes'
       and jsonb_typeof(pick) = 'object' and coalesce(jsonb_typeof(pick->'modelId'), 'null') = 'null'
       and coalesce(jsonb_typeof(scan->'score'), 'null') = 'null')
$$;

-- record_dog_scan: once a person a dog a day; {week_pickers, first_this_week} or null.
create or replace function public.board_record_dog_scan(p_uid uuid, p_dog text, p_scan text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  d dogs;
  before dog_scan_days;
  today text := ist_day();
  wk text := india_week(now());
  others int;
begin
  select * into d from dogs where id = p_dog;
  if d.id is null or d.status <> 'active' or d.archived_at is not null or p_uid is null
     or d.registered_by = p_uid then
    return null;
  end if;
  perform pg_advisory_xact_lock(hashtext('dogscan:' || p_dog));
  select * into before from dog_scan_days where dog_id = p_dog and uid = p_uid for update;
  if before.day = today then return null; end if;
  select count(*) into others from dog_scan_days where dog_id = p_dog and week = wk and uid <> p_uid;
  insert into dog_scan_days as m (dog_id, uid, day, week, at, scan_id, prev)
  values (p_dog, p_uid, today, wk, now(), p_scan,
          case when p_scan is not null and before.dog_id is not null
               then jsonb_build_object('day', before.day, 'week', before.week, 'at', before.at) end)
  on conflict (dog_id, uid) do update set day = excluded.day, week = excluded.week, at = excluded.at,
    scan_id = excluded.scan_id, prev = excluded.prev;
  insert into dog_scores as s (dog_id, scans, week_key, week_scans, name, kind, updated_at)
  values (p_dog, 1, wk, 1, d.name, coalesce(d.kind, 'street'), now())
  on conflict (dog_id) do update set scans = s.scans + 1,
    week_scans = case when s.week_key = wk then s.week_scans else 0 end + 1,
    week_key = wk, name = excluded.name, kind = excluded.kind, updated_at = now();
  return jsonb_build_object('week_pickers', others, 'first_this_week', others = 0);
end $$;

-- undo_pick ("Not {name}?", ten minutes): the pending pick and what it counted go,
-- and the offer comes back. {dog_id, points} or null.
create or replace function public.board_undo_pick(p_uid uuid, p_scan text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  c scan_confirmations;
  mt meets;
  mk dog_scan_days;
  v_owner uuid;
  v_scanned timestamptz;
  taken int := 0;
begin
  select * into c from scan_confirmations where scan_id = p_scan for update;
  if p_uid is null or c.scan_id is null or c.confirmer_uid is distinct from p_uid or c.answer <> 'yes'
     or jsonb_typeof(c.pick) is distinct from 'object' or c.status <> 'pending' or c.dog_id is null
     or now() - c.created_at < interval '0' or now() - c.created_at > interval '10 minutes' then
    return null;
  end if;
  select * into mt from meets where uid = p_uid and dog_id = c.dog_id and scan_id = p_scan for update;
  v_owner := case when c.owner_uid is not null and c.owner_uid <> p_uid then c.owner_uid end;
  select * into mk from dog_scan_days where dog_id = c.dog_id and uid = p_uid and scan_id = p_scan for update;
  select least(coalesce(created_at, c.created_at), c.created_at) into v_scanned
    from scan_receipts where scan_id = p_scan;
  v_scanned := coalesce(v_scanned, c.created_at);

  delete from scan_confirmations where scan_id = p_scan;
  if mt.uid is not null then
    taken := 5 + case when mt.first then 10 else 0 end;
    delete from meets where uid = p_uid and dog_id = c.dog_id;
    perform _unbump(p_uid, mt.week, taken, 1);
    if v_owner is not null then perform _unbump(v_owner, mt.week, 3, 0); end if;
  end if;
  if mk.dog_id is not null then
    if mk.prev is not null and mk.prev <> '{}'::jsonb then
      update dog_scan_days set day = mk.prev->>'day', week = mk.prev->>'week', at = (mk.prev->>'at')::timestamptz,
                               scan_id = null, prev = null
       where dog_id = mk.dog_id and uid = p_uid;
    else
      delete from dog_scan_days where dog_id = mk.dog_id and uid = p_uid;
    end if;
    update dog_scores set scans = greatest(0, scans - 1),
      week_scans = case when week_key = mk.week then greatest(0, week_scans - 1) else week_scans end,
      updated_at = now()
     where dog_id = mk.dog_id;
  end if;
  update confirm_quota set count = count - 1 where uid = p_uid and last = p_scan and count > 0;
  if now() - v_scanned <= interval '10 minutes' then
    insert into pending_meets (uid, dog_ids, at, scan_id) values (p_uid, '{}', v_scanned, p_scan)
    on conflict (uid) do update set dog_ids = '{}', at = excluded.at, scan_id = excluded.scan_id
      where pending_meets.scan_id = p_scan;
  end if;
  return jsonb_build_object('dog_id', c.dog_id, 'points', taken);
end $$;

create or replace function public.board_refresh_name(p_uid uuid) returns void
language sql security definer set search_path = public as $$ select public._bump(p_uid, 0, 0, 0) $$;

-- The receipt a scan leaves for submit_pick to check (write_scan_receipt).
create or replace function public.write_scan_receipt(p_scan text, r jsonb, p_ttl_hours int) returns void
language sql security definer set search_path = public as $$
  insert into scan_receipts (scan_id, uid, rows, area, mode, breed_top3, pipeline_version, crop_sha256,
                             top_dog_id, top_score, model_id, created_at, expire_at)
  values (p_scan, (r->>'uid')::uuid, coalesce(r->'rows', '{}'), r->'area', r->>'mode', r->'breedTop3',
          r->>'pipelineVersion', r->>'cropSha256', r->>'topDogId', (r->>'topScore')::float8, r->>'modelId',
          now(), now() + make_interval(hours => p_ttl_hours))
  on conflict (scan_id) do update set uid = excluded.uid, rows = excluded.rows, area = excluded.area,
    mode = excluded.mode, breed_top3 = excluded.breed_top3, pipeline_version = excluded.pipeline_version,
    crop_sha256 = excluded.crop_sha256, top_dog_id = excluded.top_dog_id, top_score = excluded.top_score,
    model_id = excluded.model_id, created_at = excluded.created_at, expire_at = excluded.expire_at
$$;

do $$
declare f text;
begin
  for f in select p.oid::regprocedure::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and (p.proname like 'board\_%' or p.proname in
              ('_bump', '_unbump', 'write_scan_receipt', 'tg_change_log', 'ist_day', 'real_name'))
  loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
end $$;

-- The log is only a cursor: two days is plenty (a service down longer reloads in full).
select cron.schedule('snoutbook-change-log', '15 * * * *',
  $$delete from public.change_log where at < now() - interval '2 days'$$);
