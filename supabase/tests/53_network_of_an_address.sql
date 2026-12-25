-- 20261225140000: which network an address belongs to, for the crash report and waitlist limits.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(8);

create function pg_temp.net(p_ip text) returns text language plpgsql as $$
begin
  perform set_config('request.headers', json_build_object('cf-connecting-ip', p_ip)::text, true);
  return public._net_hash();
end $$;

select is(pg_temp.net('2001:db8:1:2::1'), pg_temp.net('2001:db8:1:2:aaaa:bbbb:cccc:dddd'),
  'IPv6: the same /64 is one network');
select isnt(pg_temp.net('2001:db8:1:2::1'), pg_temp.net('2001:db8:1:3::1'), 'IPv6: another /64 is another one');
select isnt(pg_temp.net('203.0.113.7'), pg_temp.net('203.0.113.8'), 'IPv4: each address is its own');
select isnt(pg_temp.net('::ffff:203.0.113.7'), pg_temp.net('::ffff:203.0.113.8'), 'IPv4 written as IPv6 too');
select matches(pg_temp.net('not an address'), '^[0-9a-f]{6}$', 'anything else still gets a code');
select is(pg_temp.net(''), '-', 'no address: the shared one');

-- the hourly limit of 20 signed-out crash reports, from 20 addresses and 20 installs of one network
select is((select count(*)::int from generate_series(1, 20) i
            where pg_temp.net('2001:db8:9:9::' || to_hex(i)) is not null
              and log_app_error('E' || i, 'm', 'at f' || i, 'dart', '1.0', 'ios', gen_random_uuid()::text)),
  20, 'twenty reports from one network are stored');
do $$ begin perform pg_temp.net('2001:db8:9:9:ffff::1'); end $$;
select ok(not log_app_error('E21', 'm', 'at f21', 'dart', '1.0', 'ios', gen_random_uuid()::text),
  'the next from there is not, whichever address it comes from');

select * from finish();
rollback;
