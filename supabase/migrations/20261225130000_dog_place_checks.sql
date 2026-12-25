-- A dog's place check gets its own table (ADR-0047's placeEvidence: where two clues about a
-- dog's place were far apart, the source and ~4.9 km cell of the one not chosen).
--
-- Every app build goes on sending dogs.place_evidence, in register_dog and when a place is
-- fixed, and may read every column of dogs. So the column stays, always empty, and a trigger
-- moves what is sent into dog_place_checks. Only the service reads that table.

create table public.dog_place_checks (
  -- Checked at commit: the trigger runs before a new dog's own row is there.
  dog_id     text primary key references public.dogs (id) on delete cascade deferrable initially deferred,
  evidence   jsonb not null check (public.is_evidence(evidence)),
  updated_at timestamptz not null default now()
);
alter table public.dog_place_checks enable row level security;
revoke all on table public.dog_place_checks from public, anon, authenticated;

-- A new place without a check drops the old one, which was about the old place.
create or replace function public.tg_dog_place_moved() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.approx_geohash is distinct from old.approx_geohash then
    delete from public.dog_place_checks where dog_id = new.id;
  end if;
  return new;
end $$;

-- place_evidence was sent: it moves to its table (null: the check is removed).
create or replace function public.tg_dog_place_check() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.place_evidence is not null then
    insert into public.dog_place_checks (dog_id, evidence) values (new.id, new.place_evidence)
    on conflict (dog_id) do update set evidence = excluded.evidence, updated_at = now();
    new.place_evidence := null;
  elsif tg_op = 'UPDATE' then
    delete from public.dog_place_checks where dog_id = new.id;
  end if;
  return new;
end $$;
revoke all on function public.tg_dog_place_moved(), public.tg_dog_place_check() from public, anon, authenticated;

-- In this order (triggers run by name): "a_moved" clears, then "b_check" writes the new one.
create trigger dogs_place_a_moved before update of approx_geohash on public.dogs
  for each row execute function public.tg_dog_place_moved();
create trigger dogs_place_b_check before insert or update of place_evidence on public.dogs
  for each row execute function public.tg_dog_place_check();

-- The ones there are: writing the column again sends each through the trigger.
update public.dogs set place_evidence = place_evidence where place_evidence is not null;
