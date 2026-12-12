-- Database advisor findings (Duet 2026-12-11, L30 and L32). Each part works from the
-- catalog, so it also covers what earlier migrations added; 26_advisor_hygiene.sql checks
-- the end state.

-- L30a. 18 functions had no fixed search_path. All of them live in public and name public
-- objects without a schema, so public is what they get, plus pg_temp last.
do $$
declare f regprocedure;
begin
  for f in
    select p.oid::regprocedure from pg_proc p
     where p.pronamespace = 'public'::regnamespace and p.prokind = 'f'
       and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
       and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) c where c like 'search_path=%')
  loop
    execute format('alter function %s set search_path = public, pg_temp', f);
  end loop;
end $$;

-- L30b. core.sql's "alter default privileges in schema public ... from public" could not take
-- away EXECUTE from PUBLIC: that grant is a global default, and a per-schema default only
-- adds to it. So every function an earlier migration did not revoke by hand was callable by
-- anyone, anon included. Revoked globally now, for functions created from here on.
alter default privileges revoke execute on functions from public;

-- And for the existing SECURITY DEFINER ones (they run as their owner, so this is what
-- matters): PUBLIC goes. One that a policy, a check or a default calls must stay callable
-- by the roles whose queries run it, so anon and authenticated get it by name; explicit
-- grants made earlier (RPCs for signed-in people) stay as they are.
do $$
declare
  r record;
  used boolean;
begin
  for r in
    select p.oid, p.oid::regprocedure as sig, p.proname from pg_proc p
     where p.pronamespace = 'public'::regnamespace and p.prosecdef
       and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
       and (p.proacl is null or exists (select 1 from aclexplode(p.proacl) a
                                          where a.grantee = 0 and a.privilege_type = 'EXECUTE'))
  loop
    select exists (select 1 from pg_policies q
                    where coalesce(q.qual, '') || ' ' || coalesce(q.with_check, '') ~ ('\m' || r.proname || '\('))
        or exists (select 1 from pg_constraint c
                    where c.contype = 'c' and pg_get_constraintdef(c.oid) ~ ('\m' || r.proname || '\('))
        or exists (select 1 from pg_attrdef a
                    where pg_get_expr(a.adbin, a.adrelid) ~ ('\m' || r.proname || '\('))
      into used;
    if used then
      execute format('grant execute on function %s to anon, authenticated', r.sig);
    end if;
    execute format('grant execute on function %s to service_role', r.sig);
    execute format('revoke execute on function %s from public', r.sig);
    raise notice 'PUBLIC execute revoked: % %', r.sig, case when used then ' (kept for anon/authenticated: used by a policy)' else '' end;
  end loop;
end $$;

-- L32a. Policies called auth.uid() once per row; (select auth.uid()) is worked out once per
-- query. Same meaning, so the policies are re-stated with it.
do $$
declare
  r record;
  q text;
  c text;
  fix constant text := '(select auth.uid())';
begin
  for r in
    select schemaname, tablename, policyname, qual, with_check from pg_policies
     where schemaname in ('public', 'storage')
       and coalesce(qual, '') || coalesce(with_check, '') ~ 'auth\.uid\(\)'
  loop
    q := replace(replace(r.qual, '( SELECT auth.uid() AS uid)', fix), 'auth.uid()', fix);
    c := replace(replace(r.with_check, '( SELECT auth.uid() AS uid)', fix), 'auth.uid()', fix);
    -- (select (select auth.uid())) if a policy had it right already: undo the doubling.
    q := replace(q, '(select ' || fix || ')', fix);
    c := replace(c, '(select ' || fix || ')', fix);
    execute format('alter policy %I on %I.%I', r.policyname, r.schemaname, r.tablename)
      || case when q is not null then format(' using (%s)', q) else '' end
      || case when c is not null then format(' with check (%s)', c) else '' end;
  end loop;
end $$;

-- L32b. Foreign keys whose referencing column has no index (a delete of the referenced row
-- scans the table). One plain index each.
do $$
declare r record;
begin
  for r in
    select c.conrelid::regclass as tbl, a.attname as col, cl.relname
      from pg_constraint c
      join pg_class cl on cl.oid = c.conrelid
      join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1]
     where c.contype = 'f' and cl.relnamespace = 'public'::regnamespace and cardinality(c.conkey) = 1
       and not exists (select 1 from pg_index i where i.indrelid = c.conrelid and i.indkey[0] = c.conkey[1])
  loop
    execute format('create index %I on %s (%I)', left(r.relname || '_' || r.col || '_fk', 63), r.tbl, r.col);
    raise notice 'index for foreign key %.%', r.tbl, r.col;
  end loop;
end $$;
