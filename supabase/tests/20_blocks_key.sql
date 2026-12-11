-- M36: a deleted block's Realtime key says nothing about who blocked whom.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(4);

insert into auth.users (id) values
  ('00000000-0000-0000-0000-0000000000a8'), ('00000000-0000-0000-0000-0000000000b8');
select col_is_pk('public', 'blocks', 'id', 'blocks are keyed by a random id');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a8","role":"authenticated"}';
select lives_ok($$insert into blocks (user_id, blocked_id)
  values ('00000000-0000-0000-0000-0000000000a8', '00000000-0000-0000-0000-0000000000b8')
  on conflict (user_id, blocked_id) do nothing$$, 'the app''s upsert works');
select lives_ok($$insert into blocks (user_id, blocked_id)
  values ('00000000-0000-0000-0000-0000000000a8', '00000000-0000-0000-0000-0000000000b8')
  on conflict (user_id, blocked_id) do nothing$$, 'twice too');
select is((select count(*)::int from blocks), 1, 'one block per pair');

select * from finish();
rollback;
