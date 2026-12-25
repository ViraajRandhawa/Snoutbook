-- A dog's held key photo waits in held_heroes with its picture and map thumbnail. The table
-- had room for one per dog, so a second one held later, or after the first was deleted, had
-- no row: approving it could not bring its picture back. Now there is one per held photo,
-- and it goes when the photo does. Like the picture, the thumbnail only comes back for the
-- photo that is the dog's key photo then.
delete from public.held_heroes h where not exists (select 1 from public.dog_photos p where p.id = h.photo_id);
alter table public.held_heroes
  drop constraint held_heroes_pkey,
  add primary key (photo_id),
  add foreign key (photo_id) references public.dog_photos (id) on delete cascade;
create index held_heroes_dog on public.held_heroes (dog_id);

-- 20261210000500's, with the row per photo.
create or replace function public.hold_photo(p_photo text, p_reason text, p_score real default null)
returns boolean
language plpgsql security definer set search_path = public as $$
declare v_dog text;
begin
  select dog_id into v_dog from dog_photos where id = p_photo;
  if v_dog is null then return false; end if;
  insert into photo_holds (photo_id, dog_id, reason, score) values (p_photo, v_dog, p_reason, p_score)
  on conflict (photo_id) do nothing;
  if not found then return false; end if;
  if exists (select 1 from dogs where id = v_dog and primary_photo_id = p_photo) then
    insert into held_heroes (dog_id, photo_id, photo_base64, thumb)
    select d.id, p_photo, d.photo_base64, (select thumb from map_pins where dog_id = d.id)
      from dogs d where d.id = v_dog
    on conflict (photo_id) do nothing;
    update dogs set photo_base64 = null where id = v_dog and photo_base64 is not null;
    update map_pins set thumb = null where dog_id = v_dog and thumb is not null;
  end if;
  return true;
end $$;

create or replace function public.release_photo(p_photo text) returns boolean
language plpgsql security definer set search_path = public as $$
declare h public.held_heroes;
begin
  delete from photo_holds where photo_id = p_photo;
  if not found then return false; end if;
  select * into h from held_heroes where photo_id = p_photo;
  if h.dog_id is not null then
    update dogs set photo_base64 = h.photo_base64
     where id = h.dog_id and photo_base64 is null and primary_photo_id = p_photo;
    update map_pins set thumb = h.thumb where dog_id = h.dog_id and thumb is null
       and exists (select 1 from dogs where id = h.dog_id and primary_photo_id = p_photo);
    delete from held_heroes where photo_id = p_photo;
  end if;
  update reports set handled_at = now() where photo_id = p_photo and handled_at is null;
  return true;
end $$;
