-- M3 PR 2 (types 6 & 7): pg_cron weekly jobs for 14-day check-ins (checkIn)
-- and Monday 10:00 IST pack recap (weeklyRecap).
--
-- Berry ai-service drains push_queue via APNs and holds types 6–7 during
-- quiet hours (21:00–08:30 IST). Never enqueues an empty Monday recap.

-- Type 6: one dog per user per week whose last confirmed scan AND comment are
-- both older than 14 days (and dog itself is at least 14 days old).
create or replace function public.job_weekly_checkins() returns int
language plpgsql security definer set search_path = public as $$
declare
  n int := 0;
begin
  -- Retain 30 days of sent/failed queue history for 14-day dedup.
  delete from push_queue where created_at < now() - interval '30 days';

  with candidates as (
    select distinct on (d.registered_by)
      d.registered_by as user_id,
      d.id            as dog_id,
      d.name          as dog_name
      from dogs d
     where d.status = 'active'
       and d.archived_at is null
       and d.registered_by is not null
       and d.created_at <= now() - interval '14 days'
       and exists (
         select 1 from push_devices pd
          where pd.user_id = d.registered_by
            and pd.weekly
            and pd.platform = 'ios'
       )
       and not exists (
         select 1 from scan_confirmations sc
          where sc.dog_id = d.id
            and sc.answer = 'yes'
            and sc.status = 'approved'
            and sc.created_at >= now() - interval '14 days'
       )
       and not exists (
         select 1 from comments c
          where c.dog_id = d.id
            and c.created_at >= now() - interval '14 days'
       )
       and not exists (
         select 1 from push_queue q
          where q.kind = 'checkIn'
            and q.dog_id = d.id
            and q.created_at >= now() - interval '14 days'
       )
       and not exists (
         select 1 from push_queue q
          where q.kind = 'checkIn'
            and q.user_id = d.registered_by
            and q.created_at >= now() - interval '7 days'
       )
     order by d.registered_by, d.created_at asc, d.id asc
  )
  insert into push_queue (kind, user_id, dog_id, payload)
  select 'checkIn', user_id, dog_id, jsonb_build_object('dogName', dog_name)
    from candidates;

  get diagnostics n = row_count;
  return n;
end $$;

-- Type 7: Monday 10:00 IST recap for users with weekly = true. Skips anyone
-- with zero activity (0 spotted and 0 added) in the last 7 days.
create or replace function public.job_monday_recap() returns int
language plpgsql security definer set search_path = public as $$
declare
  n int := 0;
begin
  with weekly_users as (
    select distinct user_id
      from push_devices
     where weekly and platform = 'ios'
  ),
  user_cells as (
    select distinct pd.user_id, pc.cell
      from push_devices pd
      join push_cells pc using (token)
     where pd.weekly and pd.platform = 'ios'
  ),
  activity as (
    select
      u.user_id,
      (
        select count(*)::int
          from scan_confirmations sc
          left join map_pins mp on mp.dog_id = sc.dog_id
         where sc.answer = 'yes'
           and sc.status = 'approved'
           and sc.created_at >= now() - interval '7 days'
           and (
             sc.owner_uid = u.user_id
             or (mp.cell is not null and exists (
               select 1 from user_cells uc
                where uc.user_id = u.user_id and uc.cell = left(mp.cell, 5)
             ))
           )
      ) as spotted,
      (
        select count(*)::int
          from dogs d
          join map_pins mp on mp.dog_id = d.id
         where d.status = 'active'
           and d.archived_at is null
           and d.created_at >= now() - interval '7 days'
           and exists (
             select 1 from user_cells uc
              where uc.user_id = u.user_id and uc.cell = left(mp.cell, 5)
           )
      ) as added,
      (
        select d.area_label
          from dogs d
          join map_pins mp on mp.dog_id = d.id
          join user_cells uc on uc.user_id = u.user_id and uc.cell = left(mp.cell, 5)
         where d.status = 'active'
           and d.area_label is not null
           and btrim(d.area_label) <> ''
         order by d.created_at desc
         limit 1
      ) as area_label
      from weekly_users u
     where not exists (
       select 1 from push_queue q
        where q.kind = 'weeklyRecap'
          and q.user_id = u.user_id
          and q.created_at >= now() - interval '6 days'
     )
  )
  insert into push_queue (kind, user_id, dog_id, payload)
  select
    'weeklyRecap',
    user_id,
    null,
    jsonb_build_object(
      'spotted', spotted,
      'added', added,
      'area', coalesce(nullif(btrim(area_label), ''), '')
    )
    from activity
   where (spotted + added) > 0;

  get diagnostics n = row_count;
  return n;
end $$;

revoke all on function public.job_weekly_checkins(), public.job_monday_recap()
  from public, anon, authenticated;

-- Monday 10:00 IST = 04:30 UTC; weekly check-ins Wednesday 11:00 IST = 05:30 UTC.
select cron.schedule('snoutbook-monday-recap', '30 4 * * 1', 'select public.job_monday_recap()');
select cron.schedule('snoutbook-weekly-checkins', '30 5 * * 3', 'select public.job_weekly_checkins()');
