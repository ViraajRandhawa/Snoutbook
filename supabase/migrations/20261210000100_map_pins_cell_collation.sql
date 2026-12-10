-- The app reads pins by geohash prefix (cell >= p and cell < p || '{'), the
-- Firestore idiom. That needs byte order: hosted Postgres uses en_US.UTF-8,
-- which ignores '{', so every prefix range came back empty and the map showed
-- no dogs after the cutover (2026-12-10). Local stacks default to C, which hid it.
alter table public.map_pins alter column cell type text collate "C";
