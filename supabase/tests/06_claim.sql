begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;
select plan(13);

-- The migration's rows, as ai-service/app/admin/supa/migrate.py writes them: a guest placeholder
-- and a Google user with its identity (this is the check that auth's real tables take them).
insert into auth.users (id, email, raw_app_meta_data, is_anonymous, instance_id, aud, role,
                        raw_user_meta_data, created_at, updated_at, email_confirmed_at) values
  ('00000000-0000-0000-0000-0000000000a1', null,
   '{"provider": "legacy", "providers": [], "legacy_uid": "fbGuest"}', true,
   '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', '{}',
   '2026-11-01T10:00:00Z', '2026-11-01T10:00:00Z', null),
  ('00000000-0000-0000-0000-0000000000a2', 'g@example.com',
   '{"provider": "google", "providers": ["google"], "legacy_uid": "fbGoogle"}', false,
   '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', '{}',
   '2026-11-01T10:00:00Z', '2026-11-01T10:00:00Z', null);
insert into auth.identities (provider_id, user_id, identity_data, provider, created_at, updated_at)
values ('1234567890', '00000000-0000-0000-0000-0000000000a2',
        '{"sub": "1234567890", "email": "g@example.com"}', 'google', now(), now());
select is((select count(*)::int from auth.identities where provider = 'google' and provider_id = '1234567890'),
          1, 'a pre-made Google identity is accepted');

-- the guest's history
insert into profiles (id, display_name, legacy_uid) values ('00000000-0000-0000-0000-0000000000a1', 'Asha', 'fbGuest');
insert into dogs (id, name, sex, age_band, ear_notch, kind, registered_by) values
  ('d1', 'Bruno', 'male', 'adult', 'no', 'street', '00000000-0000-0000-0000-0000000000a1');
insert into meets (uid, dog_id) values ('00000000-0000-0000-0000-0000000000a1', 'd1');
insert into scores (uid, points, name) values ('00000000-0000-0000-0000-0000000000a1', 7, 'Asha');
insert into comments (id, dog_id, body, author_id, author_name) values
  ('c1', 'd1', 'good boy', '00000000-0000-0000-0000-0000000000a1', 'Asha');

-- the same person on Supabase: a fresh anonymous user that already made a profile and a meet
insert into auth.users (id, is_anonymous) values ('00000000-0000-0000-0000-0000000000b1', true);
insert into profiles (id, display_name) values ('00000000-0000-0000-0000-0000000000b1', 'New');
insert into meets (uid, dog_id) values ('00000000-0000-0000-0000-0000000000b1', 'd1');

select throws_ok($$select public.claim_legacy_account('fbGuest', '00000000-0000-0000-0000-0000000000ff')$$,
                 '23503', null, 'no claim onto a user that does not exist');
select ok(public.claim_legacy_account('fbGuest', '00000000-0000-0000-0000-0000000000b1') >= 5, 'claimed');
select is((select display_name || '/' || legacy_uid from profiles where id = '00000000-0000-0000-0000-0000000000b1'),
          'Asha/fbGuest', 'the legacy profile wins');
select is((select registered_by::text from dogs where id = 'd1'), '00000000-0000-0000-0000-0000000000b1', 'dog re-keyed');
select is((select count(*)::int from meets), 1, 'one meet, not two');
select is((select points from scores where uid = '00000000-0000-0000-0000-0000000000b1'), 7, 'score re-keyed');
select is((select author_id::text || '/' || body from comments where id = 'c1'),
          '00000000-0000-0000-0000-0000000000b1/good boy', 'comment re-keyed, body kept');
select is((select count(*)::int from auth.users where id = '00000000-0000-0000-0000-0000000000a1'), 0, 'placeholder gone');
select is((select raw_app_meta_data ->> 'legacy_uid' from auth.users where id = '00000000-0000-0000-0000-0000000000b1'),
          'fbGuest', 'new user carries the legacy uid');
select is(public.claim_legacy_account('fbGuest', '00000000-0000-0000-0000-0000000000b1'), 0, 'a second claim is a no-op');

select is(public.claim_legacy_account('fbGoogle', '00000000-0000-0000-0000-0000000000b1'), -1,
          'a placeholder with a Google identity is signed into, not claimed');

set local role authenticated;
select throws_ok($$select public.claim_legacy_account('fbGoogle', '00000000-0000-0000-0000-0000000000b1')$$,
                 '42501', null, 'clients cannot claim');
reset role;

select * from finish();
rollback;
