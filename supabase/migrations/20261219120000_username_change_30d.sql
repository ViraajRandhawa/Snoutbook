-- T7: change the username cooldown from 7 days to 30 days.
-- Keeps username_problem(), uniqueness, rate limiting, and same-name retry intact.
-- To change the limit later, edit the interval below.

create or replace function public.set_username(p_username text) returns text
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  me uuid := _username_caller();
  v text := lower(btrim(coalesce(p_username, '')));
  cur profiles;
begin
  if username_problem(p_username) is not null then return username_problem(p_username); end if;
  if not _username_rate_ok(me) then return 'rate_limited'; end if;
  insert into profiles (id, display_name) values (me, null) on conflict (id) do nothing;
  select * into cur from profiles where id = me for update;
  if cur.username = v then return 'ok'; end if;  -- a retried save
  if cur.username is not null and cur.username_set_at > now() - interval '30 days' then
    return 'too_soon';
  end if;
  begin
    update profiles set username = v, username_set_at = now() where id = me;
  exception when unique_violation then
    return 'taken';
  end;
  return 'ok';
end $$;

revoke all on function public.set_username(text) from public, anon, authenticated;
grant execute on function public.set_username(text) to authenticated;
