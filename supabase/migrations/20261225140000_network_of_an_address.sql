-- The per-network limits on signed-out crash reports and the Android waitlist
-- (20261215100000, 20261217100000) take an IPv6 network as its /64, which is what one home
-- or one phone is given. An IPv4 address is still its own network, also when it is written
-- as IPv6 (::ffff:a.b.c.d). The rest of _net_hash is as it was.
create or replace function public._net_hash() returns text
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare
  h json;
  ip text;
  a inet;
  s bytea;
begin
  begin
    h := nullif(current_setting('request.headers', true), '')::json;
  exception when others then
    return '-';
  end;
  ip := btrim(h ->> 'cf-connecting-ip');
  if ip is null or ip = '' then return '-'; end if;
  begin
    a := ip::inet;
    if family(a) = 6 and not a <<= inet '::ffff:0:0/96' then
      ip := text(network(set_masklen(a, 64)));
    end if;
  exception when others then
    null;  -- not an address: hashed as it came
  end;
  insert into app_error_salts (day, salt) values (current_date, gen_random_bytes(16))
    on conflict (day) do nothing;
  select salt into s from app_error_salts where day = current_date;
  return left(encode(hmac(convert_to(ip, 'utf8'), s, 'sha256'), 'hex'), 6);
end $$;
