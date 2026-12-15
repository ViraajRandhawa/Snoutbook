-- Crash reports while signed out (20261215100000): accepted with an install id, capped per
-- install and per network, deduped, and one ops alert per fingerprint an hour.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(21);

set local role anon;
set local request.jwt.claims = '{"role":"anon"}';
set local request.headers = '{"cf-connecting-ip":"203.0.113.5"}';
select ok(not log_app_error('E', 'm', 's', 'zone', '1', 'ios', p_install => 'not-a-uuid'),
  'a bad install id: dropped');
select ok(log_app_error('StateError', 'boom', e'#0 a\n#1 b', 'flutter', '1.0.0', 'ios',
  p_install => '11111111-1111-4111-8111-111111111111', p_route => '/dog/AbC123xyz/photos',
  p_os => 'ios Version 18.2', p_build => '412', p_fatal => true,
  p_at => now() - interval '30 days', p_fingerprint => repeat('ab', 20)), 'stored, signed out');
select ok(log_app_error('StateError', 'boom again', e'#0 a\n#1 b', 'flutter', '1.0.0', 'ios',
  p_install => '11111111-1111-4111-8111-111111111111', p_count => 5,
  p_fingerprint => repeat('ab', 20)), 'the same crash, seen 5 times');
select throws_ok($$select * from app_errors$$, '42501', null, 'nobody reads them from the app');
select ok((select bool_and(log_app_error('E' || i, 'm', 's', 'zone', '1', 'ios',
  p_install => '11111111-1111-4111-8111-111111111111')) from generate_series(2, 10) i),
  'up to 10 errors an hour from one install');
select ok(not log_app_error('E11', 'm', 's', 'zone', '1', 'ios',
  p_install => '11111111-1111-4111-8111-111111111111'), 'the 11th is dropped');
select ok((select bool_and(log_app_error('F' || i, 'm', 's', 'zone', '1', 'ios',
  p_install => '22222222-2222-4222-8222-222222222222')) from generate_series(1, 10) i),
  'another install on the same network: 10 more');
select ok(not log_app_error('G', 'm', 's', 'zone', '1', 'ios',
  p_install => '33333333-3333-4333-8333-333333333333'), 'past 20 an hour from one network: dropped');
set local request.headers = '{"cf-connecting-ip":"198.51.100.7"}';
select ok(log_app_error('G', 'm', 's', 'zone', '1', 'ios',
  p_install => '33333333-3333-4333-8333-333333333333'), 'another network is not held up');
reset role; set local request.jwt.claims = ''; set local request.headers = '';

select is((select hits from app_errors where fingerprint = md5('StateError|' || repeat('ab', 20))), 6, 'one row, hits 1 + 5');
select ok((select uid is null and install_id = '11111111-1111-4111-8111-111111111111'
             and net ~ '^[0-9a-f]{6}$' and fatal and build = '412' and os = 'ios Version 18.2'
             from app_errors where fingerprint = md5('StateError|' || repeat('ab', 20))), 'install, network hash and details kept');
select is((select route from app_errors where fingerprint = md5('StateError|' || repeat('ab', 20))), '/dog/:id/photos',
  'no id in the route');
select is((select happened_at from app_errors where fingerprint = md5('StateError|' || repeat('ab', 20))),
  now() - interval '7 days', 'a time far back is kept within 7 days');
select is((select count(distinct net)::int from app_errors), 2, 'two networks, no address stored');

-- No cf-connecting-ip (which only Cloudflare sets): a faked x-forwarded-for gets no bucket of its own.
set local request.headers = '{"x-forwarded-for":"192.0.2.99"}';
select ok(log_app_error('H', 'm', 's', 'zone', '1', 'ios',
  p_install => '55555555-5555-4555-8555-555555555555'), 'no Cloudflare address: still taken');
select is((select net from app_errors where kind = 'H'), '-', 'into the shared bucket, not one per faked address');

-- Ops alerts: one per fingerprint an hour, signed out and signed in each on their own
-- budget, so the public key can neither use up nor silence the signed-in alerts.
select is((select count(*)::int from ops_alerts
            where kind = 'app_error' and (detail ->> 'signed_in')::boolean is false), 10,
  'signed-out alerts stop at 10 an hour');
insert into auth.users (id) values ('00000000-0000-0000-0000-0000000000b1'),
                                   ('00000000-0000-0000-0000-0000000000b2');
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000b1","role":"authenticated"}';
select ok(log_app_error('StateError', 'boom', 's', 'flutter', '1.0.0', 'ios',
  p_install => '44444444-4444-4444-8444-444444444444', p_fingerprint => repeat('ab', 20)),
  'the same crash, signed in');
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000b2","role":"authenticated"}';
select ok(log_app_error('StateError', 'boom', 's', 'flutter', '1.0.0', 'ios',
  p_fingerprint => repeat('ab', 20)), 'and for a second signed-in person');
reset role; set local request.jwt.claims = '';
select is((select count(*)::int from ops_alerts
            where kind = 'app_error' and (detail ->> 'signed_in')::boolean
              and detail ->> 'fingerprint' = md5('StateError|' || repeat('ab', 20))), 1,
  'one signed-in alert for it, although signed-out reports of it came first');
select is((select install_id from app_errors where uid = '00000000-0000-0000-0000-0000000000b1'), null,
  'a signed-in report keeps no install id');

select * from finish();
rollback;
