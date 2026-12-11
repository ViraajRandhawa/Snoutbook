-- Abuse limits (Duet 2026-12-11): M33, M34, M38.
--
-- M33 Three throwaway accounts could hide any photo or profile photo by reporting it.
--     A report now counts towards a hide only from an account that is not anonymous,
--     is at least report_account_min_hours old (72), still exists, and is not the
--     reported person. Trusted reviewers and admins hold at once, as before.
-- M34 A report's author_id and body_snapshot came from the client, so a report could
--     name anyone and quote anything. The guard now takes both from the database.
-- M38 Nothing capped what one account could write to scans or blocks. No Supabase
--     build writes scans (the Firebase app did), so clients lose insert and update
--     there; blocks: 50 a day, 1000 in all, never yourself.

insert into public.app_limits (key, value) values
  ('report_account_min_hours', 72)
on conflict (key) do nothing;

-- Does this reporter's report count towards a hide?
create or replace function public.report_counts(p_reporter uuid, p_author uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select p_reporter is distinct from p_author
     and exists (select 1 from auth.users u
                  where u.id = p_reporter
                    and not coalesce(u.is_anonymous, false)
                    and u.created_at <= now() - make_interval(hours =>
                          coalesce((select value from app_limits where key = 'report_account_min_hours'), 72)::int))
$$;
revoke all on function public.report_counts(uuid, uuid) from public, anon, authenticated;

-- What the report quotes, from the dog itself (as the app's dogReportSnapshot).
create or replace function public.dog_report_snapshot(p_dog text) returns text
language sql stable security definer set search_path = public as $$
  select left(concat_ws(e'\n', d.name, nullif(d.area_label, ''), nullif(d.notes, '')), 1000)
    from dogs d where d.id = p_dog
$$;
revoke all on function public.dog_report_snapshot(text) from public, anon, authenticated;

-- 20261210000700's guard, with author and snapshot from the database.
create or replace function public.tg_report() returns trigger
language plpgsql security definer set search_path = public as $$
declare c public.comments;
begin
  if public.is_service() then return new; end if;
  new.reporter_id := auth.uid();
  new.created_at := now();
  new.expire_at := now() + interval '358 days';
  new.handled_at := null;
  if not exists (select 1 from public.dogs where id = new.dog_id) then
    raise exception 'no such dog' using errcode = '23503';
  end if;
  if new.target_type = 'comment' then
    select * into c from public.comments where id = new.comment_id and dog_id = new.dog_id;
    if c.id is null then
      raise exception 'no such comment' using errcode = '23503';
    end if;
    new.author_id := c.author_id;
    new.body_snapshot := left(c.body, 1000);
  elsif new.target_type = 'avatar' then
    new.author_id := (select registered_by from public.dogs where id = new.dog_id);
    new.body_snapshot := coalesce((select avatar_path from public.profiles where id = new.author_id), '');
    if new.body_snapshot = '' then
      raise exception 'no such photo' using errcode = '23503';
    end if;
  else  -- dog, photo
    new.author_id := (select registered_by from public.dogs where id = new.dog_id);
    new.body_snapshot := coalesce(public.dog_report_snapshot(new.dog_id), '');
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
  elsif (select count(distinct r.reporter_id) from reports r
          where r.photo_id = new.photo_id and r.handled_at is null
            and public.report_counts(r.reporter_id, r.author_id))
        >= (select value from app_limits where key = 'photo_report_hide_at') then
    perform public.hold_photo(new.photo_id, 'reports');
  end if;
  return null;
end $$;

create or replace function public.tg_report_avatar() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.target_type <> 'avatar' or new.handled_at is not null then return null; end if;
  if public.is_admin() or exists (select 1 from trusted_reviewers where uid = new.reporter_id)
     or (select count(distinct r.reporter_id) from reports r
          where r.target_type = 'avatar' and r.author_id = new.author_id
            and r.body_snapshot = new.body_snapshot and r.handled_at is null
            and public.report_counts(r.reporter_id, r.author_id))
        >= (select value from app_limits where key = 'photo_report_hide_at') then
    update profiles set avatar_path = null
     where id = new.author_id and avatar_path = new.body_snapshot;
  end if;
  return null;
end $$;

-- M38: scans are written by no Supabase build.
revoke insert, update on public.scans from anon, authenticated;

create or replace function public.tg_block_cap() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if public.is_service() then return new; end if;
  if new.blocked_id = new.user_id then
    raise exception 'you cannot block yourself' using errcode = '23514';
  end if;
  perform public.over_daily_cap(
    (select count(*) from blocks where user_id = new.user_id and created_at > now() - interval '1 day'),
    50, 'blocks');
  perform public.over_daily_cap((select count(*) from blocks where user_id = new.user_id), 1000, 'blocks');
  return new;
end $$;
create trigger blocks_cap before insert on public.blocks
  for each row execute function public.tg_block_cap();
