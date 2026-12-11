-- H18 (Duet 2026-12-11): a person could delete their own meets, adds, pending_meets and
-- confirm_quota rows, which reset the once-per-dog and daily caps those rows enforce and
-- let points be farmed. Only SECURITY DEFINER functions and the service delete them
-- (erase_dog, claim, the pending sweep, delete_my_account's cascade).
--
-- The same review, the other client DELETE policies:
--   scores_delete    dropped: no app path uses it; account deletion cascades.
--   profiles_delete  dropped: no app path uses it; a deleted profile left comments and the
--                    board without a name. Account deletion cascades.
--   consents_delete  dropped: the 18+ confirmation is a record we keep while the account
--                    lives; account deletion cascades.
--   pins_delete      kept: the owner removes their dog's pin (supabase_map_pin_repository).
--   conf_delete      kept: "Remove" on a sighting (sightings_review.dart) for its confirmer
--                    or an admin; submit_pick's quota counts the answer, so removing it
--                    refunds nothing.
drop policy meets_delete on public.meets;
drop policy adds_delete on public.adds;
drop policy pending_delete on public.pending_meets;
drop policy quota_delete on public.confirm_quota;
drop policy scores_delete on public.scores;
drop policy profiles_delete on public.profiles;
drop policy consents_delete on public.consents;

revoke delete on public.meets, public.adds, public.pending_meets, public.confirm_quota,
  public.scores, public.profiles, public.consents from anon, authenticated;
