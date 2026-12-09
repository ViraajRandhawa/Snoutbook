-- The Supabase build's iOS push (ADR-0049 § 6): the app registers its APNs
-- device token (ios/Runner/ApnsPlugin.swift) here, and berry sends to it.
--
-- One call instead of a plain upsert, for the two cases RLS would refuse:
-- - the token is on another account (someone signed out without the app
--   clearing it, or signed in as someone else): the phone holds the token,
--   so it moves to whoever is signed in now, and its old cells go with it;
-- - the account is at its 10 devices (a reinstall leaves its old token): the
--   oldest make room, as pushTokens/{uid} did on Firebase.
create or replace function public.save_push_device(p_token text, p_platform text, p_dog_scanned boolean)
returns void
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if me is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;
  delete from push_devices where token = p_token and user_id <> me;
  update push_devices set platform = p_platform, dog_scanned = p_dog_scanned where token = p_token;
  if not found then
    delete from push_devices where token in (
      select token from push_devices where user_id = me order by updated_at desc, token offset 9);
    insert into push_devices (token, platform, dog_scanned) values (p_token, p_platform, p_dog_scanned);
  end if;
end $$;
revoke all on function public.save_push_device(text, text, boolean) from public, anon;
grant execute on function public.save_push_device(text, text, boolean) to authenticated;
