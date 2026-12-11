-- H12: a person with a removed dog can still delete their account.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(3);

insert into auth.users (id) values ('00000000-0000-0000-0000-0000000000d1');
insert into dogs (id, name, sex, age_band, ear_notch, kind, registered_by) values
  ('dDel', 'Bruno', 'male', 'adult', 'no', 'street', null),
  ('dArc', 'Kalu', 'male', 'adult', 'no', 'street', '00000000-0000-0000-0000-0000000000d1');
update dogs set status = 'deleted', deleted_at = now(),
                deleted_by = '00000000-0000-0000-0000-0000000000d1' where id = 'dDel';
update dogs set status = 'archived' where id = 'dArc';

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000d1","role":"authenticated"}';
update dogs set name = 'X', status = 'active' where id = 'dDel';
select lives_ok($$select public.delete_my_account()$$, 'the account with a removed dog is deleted');

reset role;
select is((select count(*) from auth.users where id = '00000000-0000-0000-0000-0000000000d1'), 0::bigint,
  'the user is gone');
select is((select coalesce(registered_by::text, '') || '|' || coalesce(deleted_by::text, '') || '|' || status
             || '|' || name from dogs where id = 'dDel'), '||deleted|Bruno',
  'the removed dog keeps nobody''s name and was not brought back');

select * from finish();
rollback;
