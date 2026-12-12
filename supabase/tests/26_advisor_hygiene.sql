-- L30, L32: the advisor's findings stay fixed, for later migrations too.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(6);

select is((select count(*)::int from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.prokind = 'f'
              and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
              and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%')),
  0, 'every function has a fixed search_path');

select is((select count(*)::int from pg_proc p
            where p.pronamespace = 'public'::regnamespace and p.prosecdef
              and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
              and (p.proacl is null or exists (select 1 from aclexplode(p.proacl) a
                                                 where a.grantee = 0 and a.privilege_type = 'EXECUTE'))),
  0, 'no SECURITY DEFINER function is callable through PUBLIC');

create function public.t_new_fn() returns int language sql set search_path = public as 'select 1';
select ok(not has_function_privilege('anon', 'public.t_new_fn()', 'execute'), 'a new function is not anon''s by default');
select ok(not has_function_privilege('authenticated', 'public.t_new_fn()', 'execute'), 'nor signed-in people''s');

select is((select count(*)::int from pg_policies
            where schemaname in ('public', 'storage')
              and replace(coalesce(qual, '') || coalesce(with_check, ''), '( SELECT auth.uid() AS uid)', '')
                  ~ 'auth\.uid\(\)'),
  0, 'policies work out auth.uid() once per query');

select is((select count(*)::int from pg_constraint c
            join pg_class cl on cl.oid = c.conrelid
           where c.contype = 'f' and cl.relnamespace = 'public'::regnamespace and cardinality(c.conkey) = 1
             and not exists (select 1 from pg_index i where i.indrelid = c.conrelid and i.indkey[0] = c.conkey[1])),
  0, 'every foreign key has an index');

select * from finish();
rollback;
