-- Usernames (20261215190000, sb39): the shape, reserved and abusive names, uniqueness
-- whatever the case, the RPCs only ever touch the caller's row, the 7-day change limit,
-- freed names, deletion, the rate limit, and the computed fields the app reads.
-- The two-connection race is ai-service/tests/test_supabase_usernames.py.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(121);

insert into auth.users (id) values
  ('00000000-0000-0000-0000-0000000001a1'), ('00000000-0000-0000-0000-0000000001b2'),
  ('00000000-0000-0000-0000-0000000001c3'), ('00000000-0000-0000-0000-0000000001d4');
insert into profiles (id, display_name) values
  ('00000000-0000-0000-0000-0000000001a1', 'Asha'), ('00000000-0000-0000-0000-0000000001b2', 'Asha'),
  ('00000000-0000-0000-0000-0000000001d4', 'ਗੁਰਪ੍ਰੀਤ ਕੌਰ');   -- c3 has no profile row

-- existing rows: nobody has a username until they pick one
select is((select count(*) from profiles where username is not null
            and id::text like '00000000-0000-0000-0000-0000000001%'), 0::bigint, 'existing rows start with none');
select is((select count(*) from profiles where display_name = 'Asha'), 2::bigint, 'display names may repeat');

-- ---------------------------------------------------------------- the shape
select is(username_problem('ab'), 'invalid', '2 characters is too short');
select is(username_problem('abc'), null, '3 characters is fine');
select is(username_problem('a' || repeat('b', 19)), null, '20 characters is fine');
select is(username_problem('a' || repeat('b', 20)), 'invalid', '21 characters is too long');
select is(username_problem('Priya_K'), null, 'capitals are fine (stored lowercase)');
select is(username_problem('  priya  '), null, 'spaces around it are trimmed');
select is(username_problem('priya k'), 'invalid', 'no space inside');
select is(username_problem('priya-k'), 'invalid', 'no hyphen');
select is(username_problem('a..b'), 'invalid', 'no ".."');
select is(username_problem('a.b.c'), null, 'single dots are fine');
select is(username_problem('abc.'), 'invalid', 'no dot at the end');
select is(username_problem('.abc'), 'invalid', 'no dot at the start');
select is(username_problem('_abc'), 'invalid', 'no underscore at the start');
select is(username_problem('1abc'), 'invalid', 'no digit at the start');
select is(username_problem('abc_123'), null, 'digits after the first letter');
select is(username_problem('prіya'), 'invalid', 'Cyrillic і (look-alike) refused');
select is(username_problem('аsha'), 'invalid', 'Cyrillic а (look-alike) refused');
select is(username_problem(U&'\212Aaran'), 'invalid', 'the Kelvin sign (lowercases to k) refused');
select is(username_problem(U&'priya\00E9'), 'invalid', 'accented letters refused');
select is(username_problem('dog🐶'), 'invalid', 'emoji refused');
select is(username_problem('प्रिया'), 'invalid', 'Devanagari refused');
select is(username_problem('ਗੁਰਪ੍ਰੀਤ'), 'invalid', 'Gurmukhi refused');
select is(username_problem(U&'pri\200Bya'), 'invalid', 'zero-width space refused');
select is(username_problem(''), 'invalid', 'empty');
select is(username_problem(null), 'invalid', 'null');

-- ---------------------------------------------------------------- reserved and abusive
select is(username_problem('admin'), 'reserved', 'admin is reserved');
select is(username_problem('ADMIN'), 'reserved', 'whatever the case');
select is(username_problem('support'), 'reserved', 'support is reserved');
select is(username_problem('snoutbook_team'), 'reserved', 'anything with snoutbook in it');
select is(username_problem(n), 'reserved', 'reserved with digits or breaks: ' || n)
  from unnest(array['snoutb00k', 'snout.book', 'snout_book', 'adm1n', 'admin_', 'paw_id', 'supp0rt', 'm0d']) n;
select is(username_problem(n), null, 'not reserved: ' || n)
  from unnest(array['admiral', 'modern_dogs', 'teamu', 'snout_lover', 'deepa_widanage']) n;
select is(username_problem('b1tch'), 'reserved', 'a filtered word with a digit for a letter');
select is(username_problem('dog.bitch'), 'reserved', 'a filtered word between dots');
select is(username_problem('xfuckx'), 'reserved', 'a fragment inside a word');
select is(username_problem('chutiya99'), 'reserved', 'a Hinglish fragment');
select is(username_problem('kill.yourself'), 'reserved', 'a phrase run together');
select is(username_problem('fuuuuck'), 'reserved', 'stretched letters');
select is(username_problem('randi_kaur'), null, 'Randi is a name (L13)');
select is(username_problem('katwa.dogs'), null, 'Katwa is a town (L13)');
select is(username_problem('pakki'), null, '"pakki" is not "paki"');
select is(username_problem('scunthorpe'), null, 'whole words only, not inside other words');
select is(username_problem('nigeria_dogs'), null, 'Nigeria is fine');
select is(username_problem('dickens'), null, 'Dickens is fine');

-- ---------------------------------------------------------------- set and check, as a
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000001a1","role":"authenticated"}';
select is(username_status('asha_r'), 'available', 'free name is available');
select is(set_username('  Asha_R '), 'ok', 'a picks a name');
select is((select username from profiles where id = auth.uid()), 'asha_r', 'stored trimmed and lowercase');
select isnt((select username_set_at from profiles where id = auth.uid()), null, 'the time is kept');
select is(username_status('ASHA_R'), 'yours', 'a sees it is theirs');
select is(set_username('asha_r'), 'ok', 'saving the same name again is fine (a retried save)');
select is(set_username('asha_two'), 'too_soon', 'no second change within 7 days');
select is(set_username('admin'), 'reserved', 'reserved through the RPC');
select is(set_username('a'), 'invalid', 'invalid through the RPC');
select is(username_status('a..b'), 'invalid', 'invalid through the check');
select throws_ok($$update profiles set username = 'sneaky' where id = auth.uid()$$, '42501', null,
  'no direct update of the column, own row included');
select throws_ok($$update profiles set username_set_at = now() - interval '30 days' where id = auth.uid()$$,
  '42501', null, 'nor of the time it was set');
select throws_ok($$insert into profiles (id, display_name, username)
  values ('00000000-0000-0000-0000-0000000001c3', 'C', 'cee')$$, '42501', null, 'nor on insert');

-- ---------------------------------------------------------------- b: uniqueness
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000001b2","role":"authenticated"}';
select is(username_status('asha_r'), 'taken', 'b sees it taken');
select is(username_status('Asha_R'), 'taken', 'whatever the case');
select is(set_username('ASHA_R'), 'taken', 'b cannot claim it in capitals');
select is(set_username('bina'), 'ok', 'b picks another');
select is((select count(*) from profiles where id = '00000000-0000-0000-0000-0000000001a1'
           and username = 'asha_r'), 1::bigint, 'a still has theirs');
select throws_ok($$update profiles set username = 'stolen' where id = '00000000-0000-0000-0000-0000000001a1'$$,
  '42501', null, 'b cannot write a''s');

-- ---------------------------------------------------------------- 30 days later, a changes it
reset role; set local request.jwt.claims = '';
update profiles set username_set_at = now() - interval '30 days 1 minute'
 where id = '00000000-0000-0000-0000-0000000001a1';
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000001a1","role":"authenticated"}';
select is(set_username('asha_two'), 'ok', 'a changes it after 30 days');
select is(set_username('asha_three'), 'too_soon', 'and then waits again');

-- c, with no profile row yet, takes a's old name
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000001c3","role":"authenticated"}';
select is(username_status('asha_r'), 'available', 'the old name is free at once');
select is(set_username('asha_r'), 'ok', 'c (no profile row) claims it');
select is((select display_name from profiles where id = auth.uid()), null,
  'c''s row is made, with no display name yet');

-- d: a Gurmukhi display name next to an ASCII username
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000001d4","role":"authenticated"}';
select is(set_username('gurpreet'), 'ok', 'd picks an ASCII username');
select is((select display_name || ' @' || username from profiles where id = auth.uid()),
  'ਗੁਰਪ੍ਰੀਤ ਕੌਰ @gurpreet', 'the display name is untouched');

-- ---------------------------------------------------------------- the rate limit
select is((select count(*) from generate_series(1, 26) i where username_status('free_' || i) = 'available'),
  26::bigint, 'd checks 26 names (27 calls this minute with the pick)');
select is(username_status('free_x'), 'available', '28');
select is(username_status('free_y'), 'available', '29');
select is(username_status('free_z'), 'available', '30');
select is(username_status('free_w'), 'rate_limited', 'the 31st call in a minute is refused');
select is(set_username('gurpreet_k'), 'rate_limited', 'set_username shares the limit');
reset role; set local request.jwt.claims = '';
update username_attempts set window_start = now() - interval '61 seconds'
 where user_id = '00000000-0000-0000-0000-0000000001d4';
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000001d4","role":"authenticated"}';
select is(username_status('free_w'), 'available', 'a minute later it works again');

-- ---------------------------------------------------------------- who may call
set local request.jwt.claims = '{"role":"authenticated"}';
select throws_ok($$select set_username('nobody_x')$$, '42501', null, 'not without a user');
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000001d4","role":"authenticated","is_anonymous":true}';
select throws_ok($$select set_username('anon_x')$$, '42501', null, 'not for an anonymous session');
reset role; set local request.jwt.claims = '';
set local role anon;
select throws_ok($$select set_username('anon_x')$$, '42501', null, 'anon cannot call set_username');
select throws_ok($$select username_status('anon_x')$$, '42501', null, 'nor username_status');
reset role;

-- ---------------------------------------------------------------- usernames(ids), what the app shows
set local role anon;
select is((select username from usernames(array['00000000-0000-0000-0000-0000000001a1'::uuid])), 'asha_two',
  'signed out, a comment author''s / board row''s / registrant''s username can be read');
select is((select count(*) from usernames(array['00000000-0000-0000-0000-0000000001a1',
  '00000000-0000-0000-0000-0000000001b2', '00000000-0000-0000-0000-000000000999']::uuid[])), 2::bigint,
  'one row per person with a username, none for an unknown id');
reset role;
insert into auth.users (id) select ('00000000-0000-0000-0000-0000000' || (10000 + i)::text)::uuid
  from generate_series(1, 250) i;
insert into profiles (id, display_name, username) select ('00000000-0000-0000-0000-0000000' || (10000 + i)::text)::uuid,
  'P', 'many_' || i from generate_series(1, 250) i;
set local role anon;
select is((select count(*) from usernames(array(select ('00000000-0000-0000-0000-0000000' || (10000 + i)::text)::uuid
  from generate_series(1, 250) i))), 200::bigint, 'at most 200 ids are read');
reset role;

-- account deletion frees the name, and the comment shows none
delete from auth.users where id = '00000000-0000-0000-0000-0000000001b2';
select is((select count(*) from usernames(array['00000000-0000-0000-0000-0000000001b2'::uuid])), 0::bigint,
  'a deleted author has no username');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000001d4","role":"authenticated"}';
select is(username_status('bina'), 'available', 'deleting the account frees the name');
reset role; set local request.jwt.claims = '';

-- a username picked before the Firebase claim survives it (the legacy profile wins the row)
insert into auth.users (id, raw_app_meta_data, is_anonymous) values
  ('00000000-0000-0000-0000-0000000001e5', '{"legacy_uid": "fbOld"}', true),
  ('00000000-0000-0000-0000-0000000001f6', '{}', false);
insert into profiles (id, display_name, legacy_uid) values ('00000000-0000-0000-0000-0000000001e5', 'Old Asha', 'fbOld');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000001f6","role":"authenticated"}';
select is(set_username('early_bird'), 'ok', 'a new user picks a name before the claim');
reset role; set local request.jwt.claims = '';
select ok(claim_legacy_account('fbOld', '00000000-0000-0000-0000-0000000001f6') >= 1, 'the claim runs');
select is((select username || '|' || display_name from profiles where id = '00000000-0000-0000-0000-0000000001f6'),
  'early_bird|Old Asha', 'the claimed profile keeps the legacy name and the new username');
select is((select count(*) from profiles where username = 'early_bird'), 1::bigint, 'one row holds it');

-- display names that pose as the app or its team (sb37's ask)
select ok(display_name_reserved(n), 'reserved display name: ' || n) from unnest(array[
  'Snoutbook Team', 'Sn0utb00k T3am', 'S.n.o.u.t.b.o.o.k', 'snoutbook', 'Admin', 'The Team',
  'Official Support', 'M0derator', 'PawID', 'Team Paw.ID']) n;
select ok(not display_name_reserved(n), 'fine display name: ' || n) from unnest(array[
  'ਗੁਰਪ੍ਰੀਤ ਕੌਰ', 'Asha Kaur', 'Teamu', 'Admiral Snout', 'Deepa Widanage', 'Shilpa Widya']) n;
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000001f6","role":"authenticated"}';
select throws_ok($$update profiles set display_name = 'Snoutbook  Team' where id = auth.uid()$$,
  '23514', 'name is reserved', 'a rename to a reserved name is refused');
reset role; set local request.jwt.claims = '';
insert into auth.users (id, is_anonymous) values ('00000000-0000-0000-0000-0000000001f7', false);
insert into profiles (id, display_name) values ('00000000-0000-0000-0000-0000000001f7', 'Snoutbook Support');
select is((select display_name from profiles where id = '00000000-0000-0000-0000-0000000001f7'), null,
  'a reserved name at sign-in is stored as null, never an error');

select is((select count(*)::int from pg_proc
  where proname in ('_username_rate_ok', 'username_status', 'set_username', 'usernames', 'claim_legacy_account')
    and pronamespace = 'public'::regnamespace and prosecdef
    and 'search_path=public, pg_temp' = any(proconfig)), 5,
  'the five SECURITY DEFINER functions end their search_path with pg_temp');

select * from finish();
rollback;
