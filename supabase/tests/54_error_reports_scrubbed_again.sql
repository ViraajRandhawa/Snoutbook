-- 20261225150000: the server's own pass over an error report takes out what the phone's does
-- (scrubReport in app/lib/core/errors/crash_reporter.dart), as the privacy policy says (3.1).
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(28);

-- taken out
select is(_scrub('GET https://x.supabase.co/storage/v1/dog-photos/a/b.jpg?token=q failed', 200),
  'GET <url> failed', 'a web address');
select is(_scrub('open HTTP://Example.com/a and wss://x.supabase.co/realtime now', 200),
  'open <url> and <url> now', 'in capitals, and a live connection''s');
select is(_scrub('see www.example.com/asha for it', 200), 'see <url> for it', 'one without http');
select is(_scrub('user 3f2b8c1e-9d4a-4c7b-8e2f-1a2b3c4d5e6f gone', 200), 'user <id> gone', 'an account''s identifier');
select is(_scrub('dog 9f86d081884c7d659a2feaa0c55ad015 not found', 200), 'dog <redacted> not found',
  'a dog''s identifier');
select is(_scrub('scan aB3dE5fG7hJ9kL1mN2pQ expired', 200), 'scan <id> expired', 'a scan''s identifier');
select is(_scrub('call +91 98765 43210 or 9876543210', 200), 'call <number> or <number>', 'phone numbers');
select is(_scrub('id 12345678901234567890 x', 200), 'id <number> x', 'a longer number');
select is(_scrub('Key (username)=(asha) already exists', 200), 'Key (username)=(<value>) already exists',
  'the value in a database error');
select is(_scrub(e'Failing row contains (id, Asha, by the\ntemple).', 200), 'Failing row contains (<row>)',
  'the row in a database error, to the end: its values may have line breaks');
select is(_scrub('Failing row contains (id, Asha, Bandra We', 200), 'Failing row contains (<row>)', 'also when it was cut off');
select is(_scrub('Key (name)=(Asha (Bandra) West) already exists', 200), 'Key (name)=(<value>) already exists',
  'a value with brackets in it');
select is(_scrub('Key (name)=(Asha Bandra We', 200), 'Key (name)=(<value>)', 'and one that was cut off');
select is(_scrub('Ph.9876543210 invalid', 200), 'Ph.<number> invalid', 'a number right after a full stop');
select is(_scrub('key wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY used', 200), 'key <redacted> used', 'a key with slashes in it');
select is(_scrub('hash 9f86d081/884c7d65/9a2feaa0/c55ad015 used', 200), 'hash <redacted> used', 'as before: a hash with slashes');
select is(_scrub('scan aBcDeFgHiJkLmNoPqRsT expired', 200), 'scan <id> expired', 'an identifier without a digit');
select is(_scrub('mail asha@example.com token eyJhbGci.eyJzdWIi.c2ln', 200), 'mail <email> token <jwt>',
  'an email address and a sign-in token, as before');

-- kept: what is needed to find the fault
select is(_scrub('#0 DogPage.build (package:snoutbook/features/dogs/dog_page.dart:1234:56)', 200),
  '#0 DogPage.build (package:snoutbook/features/dogs/dog_page.dart:1234:56)', 'where it happened');
select is(_scrub('at supabase_account_deletion_repository.dart:374', 200),
  'at supabase_account_deletion_repository.dart:374', 'a long file name');
select is(_scrub('package:snoutbook/features/dogs/presentation/Page2/dog_photo_page.dart:12:3', 200),
  'package:snoutbook/features/dogs/presentation/Page2/dog_photo_page.dart:12:3', 'a long path');
select is(_scrub('SupabaseUserProfiles was null', 200), 'SupabaseUserProfiles was null', 'a class name of 20 letters');
select is(_scrub('_SupabaseConfirmationRepositoryState.initState', 200),
  '_SupabaseConfirmationRepositoryState.initState', 'a long class name');
select is(_scrub('ios Version 18.2 (Build 22C150)', 200), 'ios Version 18.2 (Build 22C150)', 'the system''s version');
select is(_scrub('Timeout after 0:02:00.000000, size 1048576', 200), 'Timeout after 0:02:00.000000, size 1048576',
  'a duration and a size');
select is(_scrub(null, 10), '', 'nothing stays nothing');
select is(length(_scrub(repeat('x1', 3000000), 6000)), 10, 'a huge text is cut first');

-- Anyone can send a report: the worst text of the full length has to be quick too.
create temp table slow (what text, ms numeric);
do $$
declare
  v record;
  t0 timestamptz;
begin
  for v in select * from (values
      ('letters', repeat('x', 6256)), ('letters and =', repeat('x=', 3128)), ('dots', repeat('a.', 3128)),
      ('capitals', repeat('aB', 3128)), ('digits', repeat('1 ', 3128)), ('brackets', repeat(')=(', 2085))) t(what, txt)
  loop
    t0 := clock_timestamp();
    perform _scrub(v.txt, 6000);
    insert into slow values (v.what, extract(epoch from clock_timestamp() - t0) * 1000);
  end loop;
end $$;
select diag('_scrub, 6256 characters: ' || string_agg(what || ' ' || round(ms) || ' ms', ', ')) from slow;
select cmp_ok((select max(ms) from slow), '<', 500::numeric, 'and it is');

select * from finish();
rollback;
