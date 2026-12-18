-- The Play test invite queue (20261218120000): only exported addresses are invited, once,
-- an hour after their export unless asked for now; gone when the address leaves; nothing
-- for anon.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(13);

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
set local request.headers = '{"cf-connecting-ip":"203.0.113.36"}';
select is(join_android_waitlist('first@gmail.com', true, true), 'joined', 'first joined');
select is(join_android_waitlist('second@gmail.com', true, true), 'joined', 'second joined');
select throws_ok('select * from waitlist_invites', '42501', null, 'anon cannot read the invites');
select throws_ok('select export_android_waitlist()', '42501', null, 'anon cannot export');
select throws_ok('select queue_waitlist_invites()', '42501', null, 'anon cannot queue');
reset role;

delete from android_waitlist where email not in ('first@gmail.com', 'second@gmail.com');
select is(queue_waitlist_invites(), 0, 'nothing exported, nothing invited');
select is(array(select export_android_waitlist()), array['first@gmail.com', 'second@gmail.com'],
  'the export: every address, oldest first');
update android_waitlist set exported_at = now() - interval '1 day' where email = 'first@gmail.com';
select is(array(select export_android_waitlist()), array['first@gmail.com', 'second@gmail.com'],
  'exporting again gives the same list');
select is((select exported_at from android_waitlist where email = 'first@gmail.com'),
  now() - interval '1 day', 'and keeps the first export time');

select is(queue_waitlist_invites(), 2, 'both exported addresses queued');
select is(
  (select array_agg(i.next_try_at = greatest(now(), a.exported_at + interval '1 hour') order by a.email)
     from waitlist_invites i join android_waitlist a on a.id = i.waitlist_id),
  array[true, true], 'each due an hour after its export, never in the past');
select is(queue_waitlist_invites(interval '0'), 0, 'queued once only');

set local role anon;
select leave_android_waitlist('second@gmail.com');
reset role;
select is((select count(*)::int from waitlist_invites), 1, 'leaving drops the invite');

select * from finish();
rollback;
