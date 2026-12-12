-- H12 (Duet 2026-12-11): deleting an account failed for anyone who had a removed (held or
-- deleted) dog. delete_my_account() clears dogs.deleted_by, and tg_dog_update refused any
-- non-service update of a deleted dog (42501), so the whole deletion rolled back.
-- The one update now allowed on a deleted dog is the one account deletion makes: the
-- person's id leaving it, nothing else changing (as tg_photo_update already allows).
-- Clients still cannot reach it: dogs_update's RLS excludes deleted dogs and neither
-- column has a client grant.
create or replace function public.tg_dog_update() returns trigger
language plpgsql as $$
begin
  if public.is_service() then
    new.updated_at := coalesce(new.updated_at, now());
    return new;
  end if;
  if old.status = 'deleted' and new.registered_by is null and new.deleted_by is null
     and to_jsonb(new) - 'registered_by' - 'deleted_by' = to_jsonb(old) - 'registered_by' - 'deleted_by' then
    return new; -- account deletion
  end if;
  if new.status = 'deleted' or old.status = 'deleted' then
    raise exception 'only the service deletes dogs' using errcode = '42501';
  end if;
  new.updated_at := now();
  if new.status = 'active' then
    new.archived_at := null;
  elsif old.status = 'active' then
    new.archived_at := now();
  else
    new.archived_at := old.archived_at;
  end if;
  if new.place_evidence is not null
     and new.approx_geohash is distinct from old.approx_geohash
     and new.place_evidence = old.place_evidence then
    new.place_evidence := null;
  end if;
  return new;
end $$;
