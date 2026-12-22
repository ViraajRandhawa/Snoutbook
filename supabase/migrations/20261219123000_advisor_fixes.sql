-- T12: Supabase advisor fixes.
-- (a) Revoke anon execute on functions that only authenticated policies / triggers call.
--     Keep anon execute on: usernames(uuid[]), dog_visible(text), photo_held(text),
--     join_android_waitlist(...), leave_android_waitlist(...), log_app_error(...).
-- (b) Add a primary key to public.android_waitlist_tries.
-- (c) All existing indexes were added within the last 10 days (2026-12-09..2026-12-18),
--     so none are dropped yet (re-evaluate after 30 days of production traffic).

revoke execute on function public.owns_dog(text) from anon;
revoke execute on function public.over_daily_cap(bigint, int, text) from anon;

alter table public.android_waitlist_tries
  add column if not exists id bigint generated always as identity primary key;
