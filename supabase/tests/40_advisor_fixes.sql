-- T12: verify anon revokes and android_waitlist_tries primary key.
begin;
select plan(6);

select is(has_function_privilege('anon', 'public.owns_dog(text)', 'EXECUTE'), false,
  'anon cannot execute owns_dog');
select is(has_function_privilege('anon', 'public.over_daily_cap(bigint, int, text)', 'EXECUTE'), false,
  'anon cannot execute over_daily_cap');
select is(has_function_privilege('authenticated', 'public.owns_dog(text)', 'EXECUTE'), true,
  'authenticated can still execute owns_dog');
select is(has_function_privilege('anon', 'public.usernames(uuid[])', 'EXECUTE'), true,
  'anon can still execute usernames');
select is(has_function_privilege('anon', 'public.dog_visible(text)', 'EXECUTE'), true,
  'anon can still execute dog_visible');
select ok(exists (
  select 1 from pg_constraint c
   where c.conrelid = 'public.android_waitlist_tries'::regclass
     and c.contype = 'p'
), 'android_waitlist_tries has a primary key');

select * from finish();
rollback;
