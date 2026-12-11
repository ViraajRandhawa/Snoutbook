-- H20 (Duet 2026-12-11): comments.author_name came from the client, so anyone could
-- post under another person's name. The server now sets it from the author's profile.
-- M3 (server side): a person with no name yet (profile missing or blank) used to be
-- refused by the 1-60 check on the name they sent; they now post as "a neighbor", the
-- name a deleted account's comments get. The column stays in the insert grant so older
-- builds that still send it keep working; what they send is ignored.
create or replace function public.tg_comment_insert() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if public.is_service() then return new; end if;
  new.author_id := auth.uid();
  new.deleted_at := null;
  new.author_name := coalesce(
    (select left(btrim(display_name), 60) from public.profiles
      where id = auth.uid() and btrim(coalesce(display_name, '')) <> ''),
    'a neighbor');
  if not exists (select 1 from public.dogs where id = new.dog_id and status = 'active') then
    raise exception 'dog is not active' using errcode = '23514';
  end if;
  perform public.over_daily_cap(
    (select count(*) from public.comments where author_id = auth.uid() and created_at > now() - interval '1 day'),
    100, 'comments');
  return new;
end $$;
