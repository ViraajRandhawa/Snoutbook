-- L6 scores of hidden dogs, L9 reporter forgotten with the account.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(4);

insert into auth.users (id) values
  ('00000000-0000-0000-0000-0000000000a9'), ('00000000-0000-0000-0000-0000000000b9');
insert into dogs (id, name, sex, age_band, ear_notch, kind, registered_by) values
  ('dV', 'Moti', 'female', 'adult', 'yes', 'street', '00000000-0000-0000-0000-0000000000a9'),
  ('dX', 'Kalu', 'male', 'adult', 'yes', 'street', '00000000-0000-0000-0000-0000000000a9');
update dogs set status = 'deleted', deleted_at = now() where id = 'dX';
insert into dog_scores (dog_id) values ('dV'), ('dX') on conflict do nothing;

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000b9","role":"authenticated"}';
select results_eq($$select dog_id from dog_scores where dog_id in ('dV', 'dX') order by 1$$,
  $$values ('dV'::text)$$, 'a deleted dog''s scores are hidden (L6)');
insert into reports (id, target_type, dog_id, body_snapshot, reason) values ('rL9', 'dog', 'dV', 'x', 'spam');

reset role; set local request.jwt.claims = '';
select is((select reporter_id::text from reports where id = 'rL9'), '00000000-0000-0000-0000-0000000000b9',
  'the report names its reporter');
delete from auth.users where id = '00000000-0000-0000-0000-0000000000b9';
select is((select reporter_id from reports where id = 'rL9'), null, 'the reporter is forgotten (L9)');
select is((select count(*)::int from reports where id = 'rL9'), 1, 'the report stays');

select * from finish();
rollback;
