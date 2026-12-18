-- The Play closed-test invite: one email to each waitlist address with the test's opt-in
-- link, sent by the AI service on berry through Resend like the confirmation email
-- (20261217300000; ai-service/app/admin/supa/welcome.py, kind PLAY_INVITE, off until
-- PLAY_INVITES=true and SNOUTBOOK_PLAY_OPTIN_URL are set).
--
-- Play admits a tester only if their address is on the test's email list, which Vortex
-- uploads as a CSV. So an address is invited only after it has gone into a CSV:
--   export_android_waitlist()   every address, oldest first, for the CSV; marks the ones
--                               not exported before with exported_at.
--   queue_waitlist_invites(d)   queues an invite for each exported address that has none,
--                               due d after its export (the time to upload the CSV). The
--                               service calls it every minute with an hour while invites are
--                               on, so later sign-ups are invited once they are in a CSV;
--                               the invite-waitlist command calls it with none, after an upload.
-- Leaving, the six-month purge or emptying the list deletes the address's invite row too.
-- Resend's idempotency key is a hash of the address, so a retry does not send twice.

alter table public.android_waitlist add column exported_at timestamptz;

create table public.waitlist_invites (
  waitlist_id bigint primary key references public.android_waitlist (id) on delete cascade,
  queued_at   timestamptz not null default now(),
  next_try_at timestamptz not null default now(),
  attempts    int not null default 0,
  sent_at     timestamptz,
  last_error  text
);
alter table public.waitlist_invites enable row level security;
revoke all on public.waitlist_invites from public, anon, authenticated;
create index waitlist_invites_due on public.waitlist_invites (next_try_at) where sent_at is null;
create index waitlist_invites_sent on public.waitlist_invites (sent_at) where sent_at is not null;

create function public.export_android_waitlist() returns setof text
language sql security definer set search_path = public, pg_temp as $$
  with u as (
    update android_waitlist set exported_at = coalesce(exported_at, now())
    returning email, created_at, id
  )
  select email from u order by created_at, id;
$$;

create function public.queue_waitlist_invites(p_delay interval default interval '1 hour')
returns int
language sql security definer set search_path = public, pg_temp as $$
  with q as (
    insert into waitlist_invites (waitlist_id, next_try_at)
    select a.id, greatest(now(), a.exported_at + p_delay)
    from android_waitlist a
    where a.exported_at is not null
      and not exists (select 1 from waitlist_invites i where i.waitlist_id = a.id)
    on conflict do nothing
    returning 1
  )
  select count(*)::int from q;
$$;

revoke all on function public.export_android_waitlist(), public.queue_waitlist_invites(interval)
  from public, anon, authenticated;
grant execute on function public.export_android_waitlist(), public.queue_waitlist_invites(interval)
  to service_role;
