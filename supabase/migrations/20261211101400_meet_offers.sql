-- M12 (Duet 2026-12-11, sb38's proposal): pending_meets held one offer per person, so a
-- second scan replaced the first one's offer and a late "yes" for scan A earned nothing,
-- or landed on scan B's offer. Now one row per (person, scan), at most 3 under ten minutes.
-- board_find_offer and board_close_offer take the scan id; without one (old AI service
-- builds) they behave as before: the newest offer, and close them all.
alter table public.pending_meets drop constraint pending_meets_pkey;
-- A scan id may be null (an offer from a build that sent none); the key needs a value.
alter table public.pending_meets add column scan_key text generated always as (coalesce(scan_id, '')) stored;
alter table public.pending_meets add constraint pending_meets_pkey primary key (uid, scan_key);
create index pending_meets_at on public.pending_meets (uid, at desc);

create or replace function public.board_offer(p_uid uuid, p_dogs text[], p_scan text default null) returns void
language sql security definer set search_path = public as $$
  insert into pending_meets (uid, dog_ids, at, scan_id) values (p_uid, p_dogs, now(), p_scan)
  on conflict (uid, scan_key) do update set dog_ids = excluded.dog_ids, at = excluded.at;
  -- The three newest stay, and nothing past its ten minutes.
  delete from pending_meets p
   where p.uid = p_uid
     and (now() - p.at > interval '10 minutes'
          or p.scan_key not in (select q.scan_key from pending_meets q where q.uid = p_uid
                                 order by q.at desc limit 3));
$$;

drop function public.board_close_offer(uuid);
create function public.board_close_offer(p_uid uuid, p_scan text default null) returns void
language sql security definer set search_path = public as $$
  delete from pending_meets where uid = p_uid and (p_scan is null or scan_key = p_scan)
$$;

-- find_offer: {scan_id} when an offer under ten minutes old covers the dog, else null. With a
-- scan id, only that scan's offer counts; without one, the newest that covers the dog.
drop function public.board_find_offer(uuid, text);
create function public.board_find_offer(p_uid uuid, p_dog text, p_scan text default null) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('scan_id', scan_id) from pending_meets
   where uid = p_uid and at <= now() and now() - at <= interval '10 minutes'
     and (p_scan is null or scan_key = p_scan)
     and (scan_id is not null or p_dog = any (dog_ids))
   order by at desc
   limit 1
$$;

-- Undoing a pick re-opens that scan's own offer (before: only if no newer scan had replaced it).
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
    on conflict (uid, scan_key) do update set dog_ids = '{}', at = excluded.at;
  end if;
  return jsonb_build_object('dog_id', c.dog_id, 'points', taken);
end $$;

revoke all on function public.board_undo_pick(uuid, text) from public, anon, authenticated;
revoke all on function public.board_offer(uuid, text[], text), public.board_close_offer(uuid, text),
  public.board_find_offer(uuid, text, text) from public, anon, authenticated;
