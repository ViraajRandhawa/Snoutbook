-- The Monday recap counted the reader's own scans and new dogs, so someone alone in an
-- area was told "1 dog spotted" about their own scan. It now counts only other people's
-- (Vortex, 2026-12-22). The rest is unchanged from 20261222110000_weekly_jobs_pending_scans.sql.

-- Type 7: Monday 10:00 IST recap for users with weekly = true. Skips anyone
-- with zero activity (0 spotted and 0 added) in the last 7 days. Only what others
-- did counts: nobody needs to hear about their own scan or their own new dog.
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
        select count(distinct sc.dog_id)::int
          from scan_confirmations sc
          join dogs d on d.id = sc.dog_id and d.status = 'active' and d.archived_at is null
          left join map_pins mp on mp.dog_id = sc.dog_id
         where sc.answer = 'yes'
           and sc.status <> 'rejected'
           and sc.created_at >= now() - interval '7 days'
           and sc.confirmer_uid is distinct from u.user_id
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
           and d.registered_by is distinct from u.user_id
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

revoke all on function public.job_monday_recap() from public, anon, authenticated;
