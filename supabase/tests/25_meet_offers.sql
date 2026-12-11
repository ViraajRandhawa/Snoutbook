-- M12: one meet offer per (person, scan); a second scan no longer replaces the first.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(9);

insert into auth.users (id) values ('00000000-0000-0000-0000-0000000000f1');

select board_offer('00000000-0000-0000-0000-0000000000f1'::uuid, array['d1'], 'scanA');
select board_offer('00000000-0000-0000-0000-0000000000f1'::uuid, array['d2'], 'scanB');
select is(board_find_offer('00000000-0000-0000-0000-0000000000f1'::uuid, 'dX', 'scanA'), '{"scan_id":"scanA"}'::jsonb, 'scan A''s offer outlives scan B');
select is(board_find_offer('00000000-0000-0000-0000-0000000000f1'::uuid, 'dX', 'scanB'), '{"scan_id":"scanB"}'::jsonb, 'and B has its own');
select is(board_find_offer('00000000-0000-0000-0000-0000000000f1'::uuid, 'dX', 'scanC'), null, 'an unknown scan has none');
update pending_meets set at = now() - interval '1 minute' where scan_id = 'scanA';
select is(board_find_offer('00000000-0000-0000-0000-0000000000f1'::uuid, 'dX'), '{"scan_id":"scanB"}'::jsonb, 'without a scan id: the newest, as before');

select board_close_offer('00000000-0000-0000-0000-0000000000f1'::uuid, 'scanB');
select is(board_find_offer('00000000-0000-0000-0000-0000000000f1'::uuid, 'dX', 'scanA'), '{"scan_id":"scanA"}'::jsonb, 'closing B leaves A');

select board_offer('00000000-0000-0000-0000-0000000000f1'::uuid, array['d3'], 'scanC');
select board_offer('00000000-0000-0000-0000-0000000000f1'::uuid, array['d4'], 'scanD');
select board_offer('00000000-0000-0000-0000-0000000000f1'::uuid, array['d5'], 'scanE');
select is((select count(*)::int from pending_meets where uid = '00000000-0000-0000-0000-0000000000f1'::uuid), 3, 'at most three');
select is(board_find_offer('00000000-0000-0000-0000-0000000000f1'::uuid, 'dX', 'scanA'), null, 'the oldest goes first');

-- (a scan's offer covers any dog, so clear those first)
select board_close_offer('00000000-0000-0000-0000-0000000000f1'::uuid);
select board_offer('00000000-0000-0000-0000-0000000000f1'::uuid, array['d6'], null);
select is(board_find_offer('00000000-0000-0000-0000-0000000000f1'::uuid, 'd6'), '{"scan_id":null}'::jsonb, 'an offer with no scan id still covers its dogs');
select board_close_offer('00000000-0000-0000-0000-0000000000f1'::uuid);
select is((select count(*)::int from pending_meets where uid = '00000000-0000-0000-0000-0000000000f1'::uuid), 0, 'closing with no scan id closes all');

select * from finish();
rollback;
