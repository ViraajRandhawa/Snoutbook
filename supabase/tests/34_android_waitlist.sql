-- The Android beta waitlist (20261217100000): validated, idempotent, capped per network and
-- per day, a honeypot, removal that tells nothing, and no reads for anon.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(26);

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
set local request.headers = '{"cf-connecting-ip":"203.0.113.34"}';

-- validation
select is(join_android_waitlist('not-an-email', true, true), 'invalid', 'no @: invalid');
select is(join_android_waitlist('a..b@gmail.com', true, true), 'invalid', 'two dots: invalid');
select is(join_android_waitlist('ab@gmail', true, true), 'invalid', 'no top-level domain: invalid');
select is(join_android_waitlist(repeat('a', 65) || '@gmail.com', true, true), 'invalid', 'local part over 64: invalid');
select is(join_android_waitlist(repeat('a', 60) || '@' || repeat('b', 200) || '.com', true, true), 'invalid', 'over 254: invalid');
select is(join_android_waitlist(null, true, true), 'invalid', 'null: invalid');
select is(join_android_waitlist('dog.walker@gmail.com', false, true), 'invalid', 'not 18+: invalid');
select is(join_android_waitlist('dog.walker@gmail.com', true, null), 'invalid', 'no consent: invalid');

-- joining, and again
select is(join_android_waitlist('  Dog.Walker@GMail.com ', true, true, 'IG'), 'joined', 'joined');
select is(join_android_waitlist('dog.walker@gmail.com', true, true), 'already', 'the same address again: already');
select is(join_android_waitlist('DOG.WALKER@gmail.com', true, true, 'wa'), 'already', 'case does not matter');
select is(join_android_waitlist('bot@example.com', true, true, null, 'http://spam'), 'joined', 'honeypot: looks joined');

-- anon reads nothing
select throws_ok($$select * from android_waitlist$$, '42501', null, 'anon cannot read the list');
select throws_ok($$select * from android_waitlist_tries$$, '42501', null, 'or the tries');
select throws_ok($$insert into android_waitlist (email, adult, email_consent) values ('x@y.in', true, true)$$,
  '42501', null, 'or write it directly');
select throws_ok($$select job_purge_android_waitlist()$$, '42501', null, 'or run the purge');

reset role; set local request.jwt.claims = '';
select is((select format('%s %s %s %s', email, source, adult, email_consent) from android_waitlist),
  'dog.walker@gmail.com ig t t', 'stored once, lower-cased, with its source');
select is((select count(*)::int from android_waitlist where email = 'bot@example.com'), 0, 'the honeypot stored nothing');
select is((select count(*)::int from ops_alerts where kind = 'waitlist' and detail = '{"source":"ig"}'), 1,
  'one waitlist alert, without the address');

-- removal says the same either way
set local role anon;
select is(leave_android_waitlist('nobody@gmail.com'), 'removed', 'an address not on the list: removed');
select is(leave_android_waitlist(' DOG.walker@gmail.com'), 'removed', 'an address on the list: removed');
reset role;
select is((select count(*)::int from android_waitlist), 0, 'and it is gone');

-- 20 calls an hour per network (13 so far from 203.0.113.34; the honeypot call isn't counted)
set local role anon;
select is((select array_agg(join_android_waitlist('x' || g || '@gmail.com', true, true) order by g)
             from generate_series(1, 9) g),
  array['joined', 'joined', 'joined', 'joined', 'joined', 'joined', 'joined', 'busy', 'busy'], 'the 21st call in an hour is refused');
set local request.headers = '{"cf-connecting-ip":"198.51.100.34"}';
select is(join_android_waitlist('other@gmail.com', true, true), 'joined', 'another network is not');

-- at most 100 new addresses a day in all
reset role;
insert into android_waitlist (email, adult, email_consent)
  select 'bulk' || g || '@gmail.com', true, true from generate_series(1, 95) g;
set local role anon;
set local request.headers = '{"cf-connecting-ip":"192.0.2.34"}';
select is(join_android_waitlist('late@gmail.com', true, true), 'busy', 'past 100 a day: busy, nothing stored');
reset role;
update android_waitlist set created_at = now() - interval '7 months' where email like 'bulk%';
select job_purge_android_waitlist();
select is((select count(*)::int from android_waitlist), 8, 'the purge deletes rows older than six months');

select * from finish();
rollback;
