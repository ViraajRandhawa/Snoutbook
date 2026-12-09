-- Dog erase and push caps for the AI service (ADR-0049). Service only.

-- erase_dog: what app/admin/dog_purge.py does on Firestore, in one transaction.
-- An open report on the dog holds it: the board rows go, the dog is marked
-- deleted (registrant moved to deleted_by) and its photos and comments stay for
-- the reviewer. Otherwise photos and unreported comments go; with no reported
-- comment left the dog row goes too (the rest cascades), else a tombstone stays.
-- p_dry: the same counts, everything rolled back.
create or replace function public.erase_dog(p_dog text, p_dry boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  d dogs%rowtype;
  held text[];
  dog_report boolean;
  n jsonb := '{}';
  c int;
  out jsonb;
  detail text;
begin
  begin
    select * into d from dogs where id = p_dog for update;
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

-- push_take: one more push under p_limit for this key today (India time).
-- Atomic, so two scans at once cannot both take the last one.
create or replace function public.push_take(p_key text, p_limit int) returns boolean
language plpgsql security definer set search_path = public as $$
declare ok boolean;
begin
  insert into push_limits as l (key, day, n) values (p_key, ist_day(), 1)
  on conflict (key) do update
    set day = excluded.day, at = now(), n = case when l.day = excluded.day then l.n + 1 else 1 end
    where l.day <> excluded.day or l.n < p_limit
  returning true into ok;
  return coalesce(ok, false);
end $$;

revoke all on function public.erase_dog(text, boolean) from public, anon, authenticated;
revoke all on function public.push_take(text, int) from public, anon, authenticated;
