-- Live updates for the app's watched screens (phase 3, ADR-0049): what was a
-- Firestore snapshot listener is a Realtime subscription. Realtime checks RLS
-- per subscriber, so nobody hears a row they could not select. Guarded: the
-- publication exists on Supabase, not on a bare Postgres.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table
      public.dogs, public.dog_photos, public.comments, public.scores,
      public.map_pins, public.scan_confirmations, public.blocks;
  end if;
end $$;
