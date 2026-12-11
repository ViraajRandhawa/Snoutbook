-- Map pins (Duet 2026-12-11): M8, M35.
--
-- M8  Archiving a dog deleted its pin, so "Undo" (or un-archiving later) brought the
--     dog back without its place on the map. Now an archived dog keeps its pin and
--     only nobody else sees it; deletion, a kind change or a lost registrant still
--     delete it, as before.
-- M35 The pet-pin consent (ADR-0033, confirmPetOnMap) says "for anyone signed in to
--     Snoutbook to see", but signed-out readers (ADR-0051) could read pet pins too.
--     They now get street dogs' pins only.

create or replace function public.tg_dog_pin() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'deleted' or new.kind is distinct from old.kind or new.kind is null
     or new.registered_by is null then
    delete from public.map_pins where dog_id = new.id;
  elsif new.name <> old.name then
    update public.map_pins set name = new.name where dog_id = new.id;
  end if;
  return null;
end $$;

-- As 20261210000500, but an archived dog's pin may still be changed (a hold clearing
-- its thumbnail, its owner tidying it); a new pin still needs an active dog.
create or replace function public.tg_pin() returns trigger
language plpgsql security definer set search_path = public as $$
declare d public.dogs;
begin
  select * into d from public.dogs where id = new.dog_id;
  if not public.is_service() then
    if d.id is null or d.registered_by is distinct from auth.uid() then
      if tg_op = 'UPDATE' and new.thumb is null
         and (new.dog_id, new.cell, new.seen_at, new.kind, new.name)
             is not distinct from (old.dog_id, old.cell, old.seen_at, old.kind, old.name) then
        return new;
      end if;
      raise exception 'not your dog' using errcode = '42501';
    end if;
  end if;
  if d.status = 'deleted' or (d.status <> 'active' and tg_op = 'INSERT')
     or d.kind is null or d.registered_by is null then
    raise exception 'dog cannot have a pin' using errcode = '23514';
  end if;
  new.kind := d.kind;
  new.name := d.name;
  if not public.is_service() then
    if tg_op = 'INSERT' or new.cell <> old.cell or new.seen_at <> old.seen_at then
      new.seen_at := now();
    end if;
  end if;
  return new;
end $$;

-- Who sees a pin: as who sees its dog (an archived dog's only by its registrant).
drop policy pins_read on public.map_pins;
create policy pins_read on public.map_pins for select to authenticated
  using (public.dog_visible(dog_id));
drop policy pins_read_anon on public.map_pins;
create policy pins_read_anon on public.map_pins for select to anon
  using (kind = 'street' and public.dog_visible(dog_id));

create or replace function public.map_pins_between(p_lo text, p_hi text)
returns setof public.map_pins
language sql stable security definer set search_path = public as $$
  select p.* from map_pins p join dogs d on d.id = p.dog_id
   where auth.uid() is not null and d.status = 'active' and p.cell >= p_lo and p.cell < p_hi
   order by p.cell limit 200
$$;
