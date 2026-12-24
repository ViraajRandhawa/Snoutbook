-- An alert before the free plan's space runs out (sb45). Past 500 MB of database Supabase
-- makes the project read-only; past our own storage cap photo uploads stop. The daily sweep
-- only noted the storage, as an event nobody is told about.

insert into public.app_limits (key, value) values ('db_cap_bytes', 500000000)
on conflict (key) do nothing;

create function public._ops_size(p_what text, p_title text, p_used bigint, p_cap bigint) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare pct int := (100 * p_used / p_cap)::int;
begin
  if pct >= 70 then
    perform ops_raise('size:' || p_what, case when pct >= 90 then 'urgent' else 'high' end,
                      format('%s: %s%% full', p_title, pct), jsonb_build_object('used', p_used, 'cap', p_cap));
  else
    perform ops_clear('size:' || p_what, 'ops_watch_size');
  end if;
end $$;

create function public.ops_watch_size() returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform _ops_size('database', 'Database', pg_database_size(current_database()),
                    (select value from app_limits where key = 'db_cap_bytes'));
  perform _ops_size('storage', 'Photo storage', storage_bytes_used(),
                    (select value from app_limits where key = 'storage_cap_bytes'));
end $$;

revoke all on function public._ops_size(text, text, bigint, bigint), public.ops_watch_size()
  from public, anon, authenticated;

select cron.schedule('snoutbook-ops-watch-size', '20 * * * *', 'select public.ops_watch_size()');
