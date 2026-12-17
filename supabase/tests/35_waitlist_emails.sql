-- The waitlist confirmation queue (20261217300000): a row for each new address and for
-- nothing else, gone when the address leaves, and no reads for anon.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(12);

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
set local request.headers = '{"cf-connecting-ip":"203.0.113.35"}';
select is(join_android_waitlist('Pup@gmail.com', true, true, 'ig'), 'joined', 'joined');
select is(join_android_waitlist('pup@gmail.com', true, true), 'already', 'again: already');
select is(join_android_waitlist('bot@gmail.com', true, true, null, 'http://spam'), 'joined', 'honeypot: looks joined');
select is(join_android_waitlist('not-an-address', true, true), 'invalid', 'invalid');
select throws_ok('select * from waitlist_emails', '42501', null, 'anon cannot read the queue');
reset role;

select is((select array_agg(a.email) from waitlist_emails w join android_waitlist a on a.id = w.waitlist_id),
  array['pup@gmail.com'], 'one queued row, for the new address only');
select is((select attempts from waitlist_emails), 0, 'not tried yet');

set local role anon;
select is(leave_android_waitlist('pup@gmail.com'), 'removed', 'leave');
reset role;
select is((select count(*)::int from waitlist_emails), 0, 'leaving drops the queued email');

-- ?src=watch is not the outside watch (#203 review P1)
set local role anon;
select is(join_android_waitlist('walker@gmail.com', true, true, 'Watch'), 'joined', 'src=watch: joined');
reset role;
select is((select source from android_waitlist where email = 'walker@gmail.com'), null, 'stored without a source');
select ok(not exists (select 1 from ops_alerts where fingerprint like 'watch:%')
  and exists (select 1 from ops_alerts where kind = 'waitlist' and fingerprint is null
              and detail ->> 'source' = 'direct'), 'a sign-up event, not a watch alert');

select * from finish();
rollback;
