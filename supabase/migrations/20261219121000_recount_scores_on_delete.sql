-- T8: deleting a dog reverses its points (add + meet + owner bonus), and
-- backfills current leaderboard totals from surviving non-deleted dogs.
--
-- Scoring rules mirror board_record_add / board_record_meet (20261209000500_service.sql):
--   adds (counted = true):    +10 points, +1 added (to adds.uid)
--   meets (scanner):          +5 (+10 if first) points, +1 met (to meets.uid)
--   meets (owner, <> scanner): +3 points (to dogs.registered_by)

create or replace function public.recount_scores(p_uids uuid[] default null) returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  wk text := india_week(now());
  n int;
begin
  with target as (
    select s.uid
      from public.scores s
     where p_uids is null or s.uid = any (p_uids)
  ),
  add_pts as (
    select a.uid,
           count(*)::int as added,
           (count(*) * 10)::int as points,
           count(*) filter (where a.week = wk)::int as week_added,
           (count(*) filter (where a.week = wk) * 10)::int as week_points
      from public.adds a
      join public.dogs d on d.id = a.dog_id
     where d.status <> 'deleted'
       and a.counted
       and (p_uids is null or a.uid = any (p_uids))
     group by a.uid
  ),
  meet_pts as (
    select m.uid,
           count(*)::int as met,
           coalesce(sum(5 + case when m.first then 10 else 0 end), 0)::int as points,
           count(*) filter (where m.week = wk)::int as week_met,
           coalesce(sum(5 + case when m.first then 10 else 0 end) filter (where m.week = wk), 0)::int as week_points
      from public.meets m
      join public.dogs d on d.id = m.dog_id
     where d.status <> 'deleted'
       and (p_uids is null or m.uid = any (p_uids))
     group by m.uid
  ),
  owner_pts as (
    select d.registered_by as uid,
           (count(*) * 3)::int as points,
           (count(*) filter (where m.week = wk) * 3)::int as week_points
      from public.meets m
      join public.dogs d on d.id = m.dog_id
     where d.status <> 'deleted'
       and d.registered_by is not null
       and d.registered_by <> m.uid
       and (p_uids is null or d.registered_by = any (p_uids))
     group by d.registered_by
  ),
  totals as (
    select t.uid,
           coalesce(a.points, 0) + coalesce(m.points, 0) + coalesce(o.points, 0) as points,
           coalesce(m.met, 0) as met,
           coalesce(a.added, 0) as added,
           coalesce(a.week_points, 0) + coalesce(m.week_points, 0) + coalesce(o.week_points, 0) as week_points,
           coalesce(m.week_met, 0) as week_met,
           coalesce(a.week_added, 0) as week_added
      from target t
      left join add_pts a on a.uid = t.uid
      left join meet_pts m on m.uid = t.uid
      left join owner_pts o on o.uid = t.uid
  )
  update public.scores s
     set points      = totals.points,
         met         = totals.met,
         added       = totals.added,
         week_key    = wk,
         week_points = totals.week_points,
         week_met    = totals.week_met,
         week_added  = totals.week_added,
         updated_at  = now()
    from totals
   where s.uid = totals.uid
     and (s.points, s.met, s.added, s.week_key, s.week_points, s.week_met, s.week_added)
         is distinct from
         (totals.points, totals.met, totals.added, wk, totals.week_points, totals.week_met, totals.week_added);
  get diagnostics n = row_count;
  return n;
end $$;

create or replace function public.tg_dog_deleted_scores() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  affected uuid[];
begin
  select array_agg(distinct u) into affected
    from (
      select a.uid as u from public.adds a where a.dog_id = new.id
      union
      select m.uid as u from public.meets m where m.dog_id = new.id
      union
      select old.registered_by as u
    ) s
   where u is not null;
  delete from public.dog_scores where dog_id = new.id;
  if affected is not null then
    perform public.recount_scores(affected);
  end if;
  return null;
end $$;

drop trigger if exists dogs_deleted_scores on public.dogs;
create trigger dogs_deleted_scores
  after update of status on public.dogs
  for each row
  when (old.status <> 'deleted' and new.status = 'deleted')
  execute function public.tg_dog_deleted_scores();

-- Ensure erase_dog also recomputes affected scores when erasing a dog directly.
create or replace function public.erase_dog(p_dog text, p_dry boolean default false) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  d dogs%rowtype;
  held text[];
  affected uuid[];
  dog_report boolean;
  n jsonb := '{}';
  c int;
  out jsonb;
  detail text;
begin
  begin
    select * into d from dogs where id = p_dog for update;
    select array_agg(distinct u) into affected
      from (
        select a.uid as u from public.adds a where a.dog_id = p_dog
        union
        select m.uid as u from public.meets m where m.dog_id = p_dog
        union
        select d.registered_by as u
        union
        select d.deleted_by as u
      ) s
     where u is not null;
    select coalesce(array_agg(distinct comment_id) filter (where target_type = 'comment'), '{}'),
           coalesce(bool_or(target_type = 'dog'), false)
      into held, dog_report
      from reports where dog_id = p_dog and handled_at is null;

    delete from map_pins where dog_id = p_dog; get diagnostics c = row_count;
    if c > 0 then n := n || jsonb_build_object('mapPins', c); end if;
    delete from meets where dog_id = p_dog; get diagnostics c = row_count;
    if c > 0 then n := n || jsonb_build_object('meets', c); end if;
    delete from adds where dog_id = p_dog; get diagnostics c = row_count;
    if c > 0 then n := n || jsonb_build_object('adds', c); end if;
    delete from scan_confirmations where dog_id = p_dog or new_dog_id = p_dog; get diagnostics c = row_count;
    if c > 0 then n := n || jsonb_build_object('scanConfirmations', c); end if;
    update scan_confirmations set pick = jsonb_set(pick, '{topDogId}', 'null')
      where pick->>'topDogId' = p_dog; get diagnostics c = row_count;
    if c > 0 then n := n || jsonb_build_object('pickGuesses', c); end if;

    if dog_report then
      held := '{}';
      if d.id is not null then
        update dogs set status = 'deleted',
               deleted_at = case when d.status = 'deleted' and d.deleted_at is not null then d.deleted_at else now() end,
               purge_held_at = now(),
               deleted_by = coalesce(d.registered_by, d.deleted_by),
               registered_by = null
         where id = p_dog;
      end if;
    else
      select coalesce(array_agg(id order by id), '{}') into held
        from comments where dog_id = p_dog and id = any(held);
      delete from dog_photos where dog_id = p_dog; get diagnostics c = row_count;
      if c > 0 then n := n || jsonb_build_object('photos', c); end if;
      delete from comments where dog_id = p_dog and not (id = any(held)); get diagnostics c = row_count;
      if c > 0 then n := n || jsonb_build_object('comments', c); end if;
      if cardinality(held) = 0 then
        delete from dogs where id = p_dog; get diagnostics c = row_count;
        if c > 0 then n := n || jsonb_build_object('dogs', c); end if;
      else
        update dogs set status = 'deleted',
               deleted_at = case when d.status = 'deleted' and d.deleted_at is not null then d.deleted_at else now() end,
               purge_held_at = now(), registered_by = null, notes = null, photo_base64 = null,
               breed_estimate = null, place_evidence = null, area_label = null, city = null
         where id = p_dog;
      end if;
    end if;

    if affected is not null then
      perform public.recount_scores(affected);
    end if;

    out := jsonb_build_object('deleted', n, 'held_comments', to_jsonb(held),
                              'held_by_dog_report', dog_report);
    if p_dry then
      raise exception 'dry run' using errcode = 'SBDRY', detail = out::text;
    end if;
  exception when sqlstate 'SBDRY' then
    get stacked diagnostics detail = pg_exception_detail;
    return detail::jsonb;
  end;
  return out;
end $$;

revoke all on function public.recount_scores(uuid[]), public.tg_dog_deleted_scores(),
  public.erase_dog(text, boolean) from public, anon, authenticated;

-- A live dog with no `adds` row (registered before the board recorded it) would
-- lose its 10 points in the recount: give it the row board_record_add writes,
-- dated when the dog was made.
create or replace function public.backfill_adds() returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  n int;
begin
  insert into public.adds (dog_id, uid, at, week, day, counted)
  select d.id, d.registered_by, d.created_at, india_week(d.created_at), ist_day(d.created_at), true
    from public.dogs d
   where d.status <> 'deleted'
     and d.registered_by is not null
  on conflict do nothing;
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.backfill_adds() from public, anon, authenticated;

-- One-time backfill of current leaderboard totals.
select public.backfill_adds();
select public.recount_scores();
