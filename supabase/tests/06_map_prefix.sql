begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(2);

select is(
  (select collation_name from information_schema.columns
    where table_schema = 'public' and table_name = 'map_pins' and column_name = 'cell'),
  'C', 'map_pins.cell is byte-ordered so prefix ranges work on any database locale');

-- The app's own range, forced through a locale that ignores punctuation.
select is(
  (select count(*)::int from (values ('ttnfv6n2'), ('w44heb5c')) v(c)
    where c collate "C" >= 't' and c collate "C" < 't{'),
  1, 'prefix t{ range finds the t cell');

select * from finish();
rollback;
