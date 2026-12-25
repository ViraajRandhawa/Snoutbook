-- Load rehearsal: 10,000 users, 20,000 dogs, 60,000 photos. CI's throwaway database only.
-- Triggers and foreign keys are off (replica), so the rows go in as they would look later.
\set ON_ERROR_STOP on
set session_replication_role = replica;
set synchronous_commit = off;
select setseed(0.48);
alter table dogs alter photo_base64 set storage external;          -- real pictures don't compress
alter table map_pins alter thumb set storage external;
alter table scan_confirmations alter crop set storage external;

create function pg_temp.u(i int) returns uuid language sql immutable as
  $$ select ('00000000-0000-4000-8000-' || lpad(to_hex(i), 12, '0'))::uuid $$;
create function pg_temp.g(n int) returns text language sql volatile as
  $$ select string_agg(substr('0123456789bcdefghjkmnpqrstuvwxyz', 1 + floor(random() * 32)::int, 1), '')
       from generate_series(1, n) $$;

insert into auth.users (id, email, created_at, email_confirmed_at, raw_app_meta_data, aud, role)
select pg_temp.u(i), 'u' || i || '@example.com', now() - random() * interval '180 days', now(),
       '{"provider":"email"}', 'authenticated', 'authenticated' from generate_series(1, 10000) i;
insert into profiles (id, display_name, username, created_at)
select pg_temp.u(i), 'User ' || i, 'user_' || i, now() - random() * interval '180 days' from generate_series(1, 10000) i;
insert into consents (user_id) select pg_temp.u(i) from generate_series(1, 10000) i;
insert into blocks (user_id, blocked_id) select pg_temp.u(i), pg_temp.u(i + 1) from generate_series(1, 9000, 9) i;

-- User 1 has 500 dogs, the others about two each. Six in ten dogs live in one city.
create temp table d as
select i, 'dog' || i as id, pg_temp.u(case when i <= 500 then 1 else 2 + (i % 9998) end) as owner,
       now() - random() * interval '180 days' as at,
       case when i % 10 < 6 then 'ttnf' || pg_temp.g(4) when i % 10 < 8 then 'tdr1' || pg_temp.g(4)
            else 't' || pg_temp.g(7) end as cell,
       case when i % 5 = 0 then 'pet' else 'street' end as kind
  from generate_series(1, 20000) i;
insert into dogs (id, name, status, sex, age_band, ear_notch, area_label, city, approx_geohash, kind,
                  photo_base64, primary_photo_id, registered_by, created_at, updated_at)
select id, 'Dog ' || i, case when i % 50 = 0 then 'archived' else 'active' end, 'female', 'adult', 'yes',
       'Area ' || (i % 300), 'City', left(cell, 5), kind, repeat(md5(id), 1200), id || '-p1', owner, at, at from d;
insert into dog_photos (id, dog_id, type, storage_path, uploaded_by, created_at, embedding, embedding_model_id)
select d.id || '-p' || n, d.id, 'body', d.id || '/' || d.id || '-p' || n || '.jpg', d.owner, d.at, v.e, 'm'
  from d cross join generate_series(1, 3) n
  join (select k, array_agg(random()::real) as e from generate_series(0, 49) k, generate_series(1, 768) group by k) v
    on v.k = (d.i + n) % 50;
insert into map_pins (dog_id, cell, kind, name, thumb, seen_at)
select id, cell, kind, 'Dog ' || i, repeat(md5(id), 125), at from d where i % 50 <> 0;
insert into storage.objects (bucket_id, name, owner_id, created_at, metadata)
select 'dog-photos', storage_path, uploaded_by::text, created_at, '{"size": 275000}' from dog_photos;

insert into comments (dog_id, body, author_id, author_name, created_at)
select case when i <= 2000 then 'dog1' else 'dog' || (1 + i % 20000) end, 'A note about this dog, number ' || i,
       pg_temp.u(1 + i % 10000), 'User', now() - random() * interval '90 days' from generate_series(1, 100000) i;
insert into meets (uid, dog_id, at, week, first)
select pg_temp.u(1 + i % 10000), 'dog' || (1 + (i * 7919) % 20000), now() - random() * interval '90 days', '2026-W52', i % 9 = 0
  from generate_series(1, 200000) i on conflict do nothing;
insert into meets (uid, dog_id, week) select pg_temp.u(2), 'dog' || i, '2026-W52' from generate_series(1, 3000) i on conflict do nothing;
insert into adds (dog_id, uid, at, week, day) select id, owner, at, '2026-W52', at::date::text from d;
insert into scores (uid, points, met, added, week_key, week_points, week_met, week_added, name)
select pg_temp.u(i), i % 977, i % 97, i % 13, case when i % 3 = 0 then '2026-W52' else '2026-W40' end, i % 211, i % 31, i % 5,
       'User ' || i from generate_series(1, 10000) i;
insert into dog_scores (dog_id, scans, week_key, week_scans, name, kind)
select id, i % 501, case when i % 3 = 0 then '2026-W52' else '2026-W40' end, i % 53, 'Dog ' || i, kind from d;
insert into dog_scan_days (dog_id, uid, day, week, at)
select 'dog' || (1 + (i * 31) % 20000), pg_temp.u(1 + i % 10000), '2026-12-25', '2026-W52', now() - random() * interval '8 days'
  from generate_series(1, 40000) i on conflict do nothing;
insert into scan_receipts (scan_id, uid, rows, area, mode, created_at, expire_at)
select 'r' || i, pg_temp.u(1 + i % 10000), '{}', '{"dog1":{"score":null},"dog2":{"score":null}}', 'area', t, t + interval '24 hours'
  from (select i, now() - random() * interval '25 hours' as t from generate_series(1, 30000) i) x;
insert into scan_confirmations (scan_id, dog_id, confirmer_uid, owner_uid, answer, status, crop, scan, created_at)
select 'c' || i, d.id, pg_temp.u(1 + i % 10000), d.owner, 'yes', case when i % 4 = 0 then 'pending' else 'approved' end,
       decode(repeat(md5(d.id), 2800), 'hex'), '{}', now() - random() * interval '60 days'
  from generate_series(1, 20000) i join d on d.i = 1 + (i::bigint * 104729) % 20000;
insert into push_devices (token, user_id, platform, comments, weekly)
select 'token-' || lpad(i::text, 60, '0'), pg_temp.u(i), 'ios', true, i % 2 = 0 from generate_series(1, 8000) i;
insert into push_cells (token, kind, cell)
select 'token-' || lpad(i::text, 60, '0'), k, 'ttnf' || substr('0123456789bcdefghjkmnpqrstuvwxyz', 1 + i % 32, 1)
  from generate_series(1, 8000) i, unnest(array['nearNew', 'nearSeen']) k;
insert into push_queue (kind, user_id, dog_id, payload, created_at, sent_at)
select 'dogNote', pg_temp.u(1 + i % 8000), 'dog' || (1 + i % 20000), '{}', now() - random() * interval '30 days', now()
  from generate_series(1, 60000) i;
insert into change_log (tbl, id, dog_id, at)
select 'dogs', 'dog' || (1 + i % 20000), 'dog' || (1 + i % 20000), now() - random() * interval '1 day' from generate_series(1, 60000) i;
insert into app_errors (uid, fingerprint, kind, message, stack, origin, app_version, platform, first_at, last_at)
select pg_temp.u(1 + i % 10000), 'f' || i % 200, 'Error', 'message', repeat('stack ', 300), 'flutter', '1.0', 'ios', t, t
  from (select i, now() - random() * interval '30 days' as t from generate_series(1, 20000) i) x;
insert into photo_checks (photo_id, dog_id, uid, verdict, score, model_id, created_at)
select id, dog_id, uploaded_by, 'ok', 0.1, 'm', created_at from dog_photos;
insert into welcome_emails (user_id, sent_at) select pg_temp.u(i), now() - interval '20 days' from generate_series(1, 10000) i;
insert into push_limits (key, day, n) select 'k_' || i, '2026-12-25', 1 from generate_series(1, 30000) i;
analyze;
