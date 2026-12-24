-- job_monday_recap: the same recap as 20261222120000, worked out for everyone at once
-- instead of once per person (sb45). With 10,000 made-up people it ran past 20 s.

create or replace function public.job_monday_recap() returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  n int := 0;
begin
  with weekly_users as (
    select distinct pd.user_id
      from push_devices pd
     where pd.weekly and pd.platform = 'ios'
       and not exists (
         select 1 from push_queue q
          where q.kind = 'weeklyRecap'
            and q.user_id = pd.user_id
            and q.created_at >= now() - interval '6 days')
  ),
  user_cells as materialized (
    select distinct u.user_id, pc.cell
      from weekly_users u
      join push_devices pd on pd.user_id = u.user_id and pd.weekly and pd.platform = 'ios'
      join push_cells pc using (token)
  ),
  -- One row per scanned dog: did two different people scan it, and if not, who did.
  scanned as materialized (
    select sc.dog_id, sc.owner_uid, left(mp.cell, 5) as cell,
           min(sc.confirmer_uid::text) as one,
           bool_or(sc.confirmer_uid is null)
             or min(sc.confirmer_uid::text) <> max(sc.confirmer_uid::text) as several
      from scan_confirmations sc
      join dogs d on d.id = sc.dog_id and d.status = 'active' and d.archived_at is null
      left join map_pins mp on mp.dog_id = sc.dog_id
     where sc.answer = 'yes'
       and sc.status <> 'rejected'
       and sc.created_at >= now() - interval '7 days'
     group by sc.dog_id, sc.owner_uid, left(mp.cell, 5)
  ),
  spotted as (
    select user_id, count(distinct dog_id)::int as n
      from (
        select u.user_id, s.dog_id
          from scanned s join weekly_users u on u.user_id = s.owner_uid
         where s.several or s.one <> u.user_id::text
        union all
        select uc.user_id, s.dog_id
          from scanned s join user_cells uc on uc.cell = s.cell
         where s.several or s.one <> uc.user_id::text
      ) hits
     group by user_id
  ),
  added as (
    select uc.user_id, count(*)::int as n
      from dogs d
      join map_pins mp on mp.dog_id = d.id
      join user_cells uc on uc.cell = left(mp.cell, 5)
     where d.status = 'active'
       and d.archived_at is null
       and d.created_at >= now() - interval '7 days'
       and d.registered_by is distinct from uc.user_id
     group by uc.user_id
  ),
  -- The newest dog with an area name: per cell first, then per person.
  cell_area as (
    select distinct on (left(mp.cell, 5)) left(mp.cell, 5) as cell, d.area_label, d.created_at
      from dogs d
      join map_pins mp on mp.dog_id = d.id
     where d.status = 'active'
       and btrim(coalesce(d.area_label, '')) <> ''
     order by left(mp.cell, 5), d.created_at desc
  ),
  user_area as (
    select distinct on (uc.user_id) uc.user_id, ca.area_label
      from user_cells uc join cell_area ca using (cell)
     order by uc.user_id, ca.created_at desc
  )
  insert into push_queue (kind, user_id, dog_id, payload)
  select 'weeklyRecap', u.user_id, null,
         jsonb_build_object(
           'spotted', coalesce(s.n, 0),
           'added', coalesce(a.n, 0),
           'area', coalesce(btrim(ua.area_label), ''))
    from weekly_users u
    left join spotted s using (user_id)
    left join added a using (user_id)
    left join user_area ua using (user_id)
   where coalesce(s.n, 0) + coalesce(a.n, 0) > 0;

  get diagnostics n = row_count;
  return n;
end $$;

revoke all on function public.job_monday_recap() from public, anon, authenticated;
