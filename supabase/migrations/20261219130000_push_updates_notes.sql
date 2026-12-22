-- M3 PR 1 (types 4 & 5): push prefs for comments/weekly, push_queue, and
-- comment trigger for "New note on your dog" (dogNote) and "Follow-up note"
-- (noteReply). Berry's upkeep job drains push_queue via APNs.
--
-- Keeps the existing 3-arg save_push_device overload so older app builds keep
-- working; new builds call the 5-arg overload.

alter table public.push_devices
  add column if not exists comments boolean not null default false,
  add column if not exists weekly   boolean not null default false;

create or replace function public.save_push_device(
  p_token       text,
  p_platform    text,
  p_dog_scanned boolean,
  p_comments    boolean,
  p_weekly      boolean
)
returns void
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if me is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;
  delete from push_devices where token = p_token and user_id <> me;
  update push_devices
     set platform = p_platform,
         dog_scanned = p_dog_scanned,
         comments = p_comments,
         weekly = p_weekly,
         updated_at = now()
   where token = p_token;
  if not found then
    delete from push_devices where token in (
      select token from push_devices where user_id = me order by updated_at desc, token offset 9);
    insert into push_devices (token, platform, dog_scanned, comments, weekly)
    values (p_token, p_platform, p_dog_scanned, p_comments, p_weekly);
  end if;
end $$;
revoke all on function public.save_push_device(text, text, boolean, boolean, boolean) from public, anon;
grant execute on function public.save_push_device(text, text, boolean, boolean, boolean) to authenticated;

-- Outbox drained by berry ai-service (app/admin/supa/push.py). Service only.
create table if not exists public.push_queue (
  id         bigint generated always as identity primary key,
  kind       text not null check (kind in ('dogNote', 'noteReply', 'checkIn', 'weeklyRecap')),
  user_id    uuid not null references auth.users (id) on delete cascade,
  dog_id     text,
  payload    jsonb not null default '{}',
  not_before timestamptz not null default now(),
  created_at timestamptz not null default now(),
  sent_at    timestamptz,
  attempts   int not null default 0
);
-- The foreign key to auth.users (account deletion cascades through it).
create index if not exists push_queue_user on public.push_queue (user_id);
create index if not exists push_queue_pending
  on public.push_queue (not_before, id) where sent_at is null and attempts < 3;
create index if not exists push_queue_sent_kind
  on public.push_queue (kind, user_id, sent_at) where sent_at is not null;

alter table public.push_queue enable row level security;
revoke all on table public.push_queue from public, anon, authenticated;

-- True when either account has blocked the other.
create or replace function public.is_blocked_pair(p_a uuid, p_b uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from blocks
     where (user_id = p_a and blocked_id = p_b)
        or (user_id = p_b and blocked_id = p_a)
  );
$$;
revoke all on function public.is_blocked_pair(uuid, uuid) from public, anon, authenticated;

-- Enqueue type 4 (dogNote -> owner) and type 5 (noteReply -> 30-day commenters)
-- when someone posts a comment on an active dog. Never stores commenter identity
-- or exact coordinates in the push payload.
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
      jsonb_build_object('dogName', d_name, 'snippet', left(new.body, 140))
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
revoke all on function public.enqueue_comment_pushes() from public, anon, authenticated;

drop trigger if exists comments_enqueue_pushes on public.comments;
create trigger comments_enqueue_pushes
  after insert on public.comments
  for each row execute function public.enqueue_comment_pushes();
