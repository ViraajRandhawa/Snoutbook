-- H10: a profile row is made whatever the sign-in name looks like.
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(8);

insert into auth.users (id) values
  ('00000000-0000-0000-0000-0000000000a1'), ('00000000-0000-0000-0000-0000000000a2'),
  ('00000000-0000-0000-0000-0000000000a3');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a1","role":"authenticated"}';
-- 45 Devanagari code points (more UTF-16 units and fewer graphemes than that)
select lives_ok($$insert into profiles (id, display_name)
  values (auth.uid(), repeat('क्षि', 11) || 'क')$$, 'a long Indic name still makes the row');
select is((select char_length(display_name) from profiles where id = auth.uid()), 40,
  'cut to 40 code points');
update profiles set display_name = '  Ravi   Kumar ' where id = auth.uid();
select is((select display_name from profiles where id = auth.uid()), 'Ravi Kumar', 'a rename is tidied');
select throws_ok($$update profiles set display_name = '   ' where id = auth.uid()$$, '23514', null,
  'a rename cannot blank the name');

set local request.jwt.claims = '{"sub":"00000000-0000-0000-0000-0000000000a2","role":"authenticated"}';
select lives_ok($$insert into profiles (id, display_name) values (auth.uid(), '')$$,
  'a blank sign-in name still makes the row');
select is((select display_name from profiles where id = auth.uid()), null, 'stored as not chosen yet');
update profiles set display_name = 'Asha' where id = auth.uid();
select is((select display_name from profiles where id = auth.uid()), 'Asha', 'the name is set later');

reset role;
select is(public.clean_name(repeat('a', 39) || ' b'), repeat('a', 39), 'no trailing space after the cut');

select * from finish();
rollback;
