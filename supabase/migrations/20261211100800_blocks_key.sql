-- M36 (Duet 2026-12-11): Realtime sends a DELETE to every subscriber of a table with
-- the deleted row's primary key and no RLS check (deletes can't be checked: the row is
-- gone). blocks' key was (user_id, blocked_id), so anyone listening heard who unblocked
-- whom. The key is now a random id; the pair stays unique, so the app's upsert
-- (onConflict user_id,blocked_id), its delete by the pair, the loader and merge work
-- as before.
alter table public.blocks add column id uuid not null default gen_random_uuid();
alter table public.blocks drop constraint blocks_pkey;
alter table public.blocks add primary key (id);
alter table public.blocks add constraint blocks_pair unique (user_id, blocked_id);
create index blocks_blocked on public.blocks (blocked_id);
