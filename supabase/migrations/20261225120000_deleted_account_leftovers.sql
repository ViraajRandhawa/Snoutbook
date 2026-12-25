-- What a deleted account, or a deleted note, still left behind (privacy policy 13.2).
--
-- 1. A handled report lost the deleted account's id in the daily sweep, but kept the text
--    they wrote for up to 358 days. The sweep now empties that too. Open reports keep both.
-- 2. dog_scan_days (who scanned which dog, 8 days) and push_limits (keys that end in the
--    account's id, 2 days) have no foreign key to auth.users, so they outlived the account.
-- 3. push_queue held the first 140 characters of a note for 30 days, whatever happened to
--    the note, and a note deleted before its push went out was still pushed. The queue now
--    holds the note's id; berry reads the words when it sends (app/admin/supa/push.py).
--    Either half may go live first: berry's older code finds no words and says "Someone
--    left a note on ...", its newer code still sends a row that has them.

create or replace function public.tg_user_gone_traces() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  delete from public.dog_scan_days where uid = old.id;
  delete from public.push_limits where right(key, 36) = old.id::text;
  return old;
end $$;
revoke all on function public.tg_user_gone_traces() from public, anon, authenticated;
drop trigger if exists user_gone_traces on auth.users;
create trigger user_gone_traces after delete on auth.users
  for each row execute function public.tg_user_gone_traces();

-- 20261209000400_jobs.sql's sweep, with the text of reports whose author is gone.
create or replace function public.job_daily_sweep() returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  out jsonb := '{}';
  n int;
  used bigint := public.storage_bytes_used();
  cap bigint := (select value from app_limits where key = 'storage_cap_bytes');
begin
  delete from dog_scan_days where at < now() - interval '8 days';
  get diagnostics n = row_count; out := out || jsonb_build_object('dog_scan_days', n);
  delete from push_limits where at < now() - interval '2 days';
  get diagnostics n = row_count; out := out || jsonb_build_object('push_limits', n);
  delete from reports where expire_at < now();
  get diagnostics n = row_count; out := out || jsonb_build_object('reports', n);
  delete from report_alerts where expire_at < now();
  update reports r set reporter_id = null
   where r.handled_at is not null and r.reporter_id is not null
     and not exists (select 1 from auth.users u where u.id = r.reporter_id);
  update reports r set author_id = null
   where r.handled_at is not null and r.author_id is not null
     and not exists (select 1 from auth.users u where u.id = r.author_id);
  -- No author any more: the text they wrote (or their dog's name and notes) goes too.
  update reports set body_snapshot = ''
   where handled_at is not null and author_id is null and body_snapshot <> '';
  delete from dog_scores s where not exists (select 1 from dogs d where d.id = s.dog_id and d.status = 'active');
  get diagnostics n = row_count; out := out || jsonb_build_object('dog_scores', n);
  delete from ops_alerts where at < now() - interval '90 days';
  -- Warn at 70 % of our cap, every day it stays there.
  if used > cap * 0.7 then
    insert into ops_alerts (kind, detail) values ('storage', jsonb_build_object('used', used, 'cap', cap));
  end if;
  return out || jsonb_build_object('storage_used', used);
end $$;

-- 20261219130000_push_updates_notes.sql's trigger function, with the note's id for its words.
create or replace function public.enqueue_comment_pushes() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  d_name text;
  d_owner uuid;
begin
  if new.author_id is null then
    return new;
  end if;
  select name, registered_by into d_name, d_owner
    from dogs
   where id = new.dog_id and status = 'active' and archived_at is null;
  if not found then
    return new;
  end if;

  -- Type 4: new note on your dog (never for your own note, never when blocked).
  if d_owner is not null
     and d_owner <> new.author_id
     and not public.is_blocked_pair(d_owner, new.author_id)
     and exists (
       select 1 from push_devices
        where user_id = d_owner and comments and platform = 'ios'
     ) then
    insert into push_queue (kind, user_id, dog_id, payload)
    values (
      'dogNote',
      d_owner,
      new.dog_id,
      jsonb_build_object('dogName', d_name, 'commentId', new.id)
    );
  end if;

  -- Type 5: follow-up note for people who commented in the last 30 days.
  insert into push_queue (kind, user_id, dog_id, payload)
  select distinct
    'noteReply',
    c.author_id,
    new.dog_id,
    jsonb_build_object('dogName', d_name)
    from comments c
   where c.dog_id = new.dog_id
     and c.author_id is not null
     and c.author_id <> new.author_id
     and (d_owner is null or c.author_id <> d_owner)
     and c.created_at >= now() - interval '30 days'
     and not public.is_blocked_pair(c.author_id, new.author_id)
     and exists (
       select 1 from push_devices pd
        where pd.user_id = c.author_id and pd.comments and pd.platform = 'ios'
     );

  return new;
end $$;

-- Once, for what is there now. (The next daily sweep empties the old reports.)
delete from public.dog_scan_days d where not exists (select 1 from auth.users u where u.id = d.uid);
update public.push_queue set payload = payload - 'snippet' where payload ? 'snippet';
