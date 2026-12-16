-- 20261216120000: a deleted account's id leaves its sign-up alert; the row stays.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(5);

insert into auth.users (id, email_confirmed_at, raw_app_meta_data) values
  ('00000000-0000-0000-0000-0000000033a1', now(), '{"provider":"apple"}'),
  ('00000000-0000-0000-0000-0000000033b1', now(), '{"provider":"google"}');
select is((select count(*)::int from ops_alerts where kind = 'signup'
            and detail ->> 'user_id' in ('00000000-0000-0000-0000-0000000033a1',
                                         '00000000-0000-0000-0000-0000000033b1')),
  2, 'each confirmed sign-up has an alert naming the account');

delete from auth.users where id = '00000000-0000-0000-0000-0000000033a1';
select is((select count(*)::int from ops_alerts where detail ->> 'user_id' = '00000000-0000-0000-0000-0000000033a1'),
  0, 'the deleted account is named in no alert');
select is((select count(*)::int from ops_alerts where kind = 'signup' and not detail ? 'user_id'
            and detail ->> 'provider' = 'apple'),
  1, 'its sign-up alert stays, with how it signed in');
select is((select count(*)::int from ops_alerts where detail ->> 'user_id' = '00000000-0000-0000-0000-0000000033b1'),
  1, 'another account''s alert is untouched');
select is((select count(*)::int from ops_alerts where kind = 'signup' and not detail ? 'user_id'
            and detail ->> 'provider' = 'google'),
  0, 'and keeps its id');

select * from finish();
rollback;
