-- The claim (ADR-0049, plan § 5): a person's Firebase rows, moved by the migration onto a
-- placeholder user (auth.users.raw_app_meta_data->>'legacy_uid'), re-keyed to the user they
-- sign in as on Supabase. The ai-service calls it after it has verified the person's Firebase
-- ID token, so knowing a legacy uid is never enough. Service only; idempotent (a second call
-- finds no placeholder and returns 0).
--
-- Where the new user already has a row the legacy one would collide with (a profile made in
-- the seconds before the claim, a meet of the same dog), the legacy row wins: it is the one
-- with the history. A placeholder that already has a Google, Apple or email identity (the
-- migration pre-made it from the Auth export) is not moved: that person signs in with it and
-- lands on it, so the claim returns -1 and the app says so. Then the placeholder is deleted; every column that holds a person is
-- listed below, so the cascade has nothing left to take.

create or replace function public.claim_legacy_account(p_legacy text, p_new uuid) returns int
language plpgsql security definer set search_path = public as $$
declare
  v_old uuid;
  v_anon boolean;
  v_n int := 0;
  k int;
  t text;
  c text;
begin
  if p_legacy is null or p_legacy = '' or p_new is null then
    raise exception 'legacy uid and new user are required' using errcode = '22023';
  end if;
  if not exists (select 1 from auth.users where id = p_new) then
    raise exception 'no user %', p_new using errcode = '23503';
  end if;
  select id, coalesce(is_anonymous, false) into v_old, v_anon from auth.users
   where raw_app_meta_data ->> 'legacy_uid' = p_legacy and id <> p_new
   for update;
  if v_old is null then
    return 0;
  end if;
  if not v_anon then
    return -1;
  end if;

  -- one row per person: the legacy row replaces the new user's
  foreach t in array array['profiles:id', 'consents:user_id', 'scores:uid', 'pending_meets:uid',
                           'confirm_quota:uid'] loop
    c := split_part(t, ':', 2); t := split_part(t, ':', 1);
    execute format('delete from %I where %I = $1 and exists (select 1 from %I where %I = $2)', t, c, t, c)
      using p_new, v_old;
  end loop;
  -- one row per person and something else: drop the new user's duplicates
  delete from blocks x where x.user_id = p_new and exists
    (select 1 from blocks o where o.user_id = v_old and o.blocked_id = x.blocked_id);
  delete from blocks x where x.blocked_id = p_new and exists
    (select 1 from blocks o where o.blocked_id = v_old and o.user_id = x.user_id);
  delete from meets x where x.uid = p_new and exists
    (select 1 from meets o where o.uid = v_old and o.dog_id = x.dog_id);
  delete from dog_scan_days x where x.uid = p_new and exists
    (select 1 from dog_scan_days o where o.uid = v_old and o.dog_id = x.dog_id);

  foreach t in array array[
    'profiles:id', 'consents:user_id', 'blocks:user_id', 'blocks:blocked_id', 'dogs:registered_by',
    'dogs:deleted_by', 'dog_photos:uploaded_by', 'comments:author_id', 'reports:author_id',
    'reports:reporter_id', 'scans:scanned_by', 'scores:uid', 'dog_scan_days:uid', 'meets:uid',
    'adds:uid', 'pending_meets:uid', 'scan_receipts:uid', 'scan_confirmations:confirmer_uid',
    'scan_confirmations:owner_uid', 'confirm_quota:uid', 'push_devices:user_id'] loop
    c := split_part(t, ':', 2); t := split_part(t, ':', 1);
    execute format('update %I set %I = $1 where %I = $2', t, c, c) using p_new, v_old;
    get diagnostics k = row_count;
    v_n := v_n + k;
  end loop;
  update scan_confirmations set reviewed_by = p_new::text where reviewed_by = v_old::text;
  get diagnostics k = row_count;
  v_n := v_n + k;

  -- the new user carries the legacy uid from now on (an admin flag too, if the placeholder had it)
  update auth.users set raw_app_meta_data = coalesce(raw_app_meta_data, '{}'::jsonb)
         || jsonb_build_object('legacy_uid', p_legacy)
         || coalesce((select jsonb_build_object('admin', true) from auth.users
                       where id = v_old and (raw_app_meta_data ->> 'admin')::boolean), '{}'::jsonb)
   where id = p_new;
  delete from auth.users where id = v_old;
  return v_n;
end $$;

revoke all on function public.claim_legacy_account(text, uuid) from public, anon, authenticated;
