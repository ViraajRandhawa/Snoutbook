# Devlog 2026-12-10-001: Cutover to Supabase

> **Purpose:** Records development session 001 of 2026-12-10 (sb24: the cutover window, build-day steps 3 onwards).
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [Cutover runbook](../../06-operations/supabase-cutover.md), [ADR-0049](../../02-architecture/decisions/ADR-0049-supabase.md), [legal drafts](../../06-operations/store-submission/supabase-legal-drafts.md)

| Field | Value |
|---|---|
| **Date** | 2026-12-10 |
| **Session objective** | Vortex: "yeah switch to supabase RN". Run the runbook's build day from step 3 (General had merged #86, rebuilt berry and uploaded TestFlight 3031). |
| **Time spent** | ~1 hour (agent) |
| **Overall project progress** | Round 7: the backend is on Supabase; 3031 is internal only, not announced |

## Tasks completed

- **Firestore is read-only** from 07:27 IST. The rules went out through the Rules REST API with the berry service account. They were generated from the *live* ruleset, which differs from the repo's `firestore.rules` by round-8 write checks that were never deployed. All 49 writes became `if false`, and 6 write probes were denied. Storage rules are untouched (#83's stay unreleased). Rollback: release ruleset `c612206b-…`.
- **Final export:** `/srv/backups/snoutbook/firebase-final/` (mode 700). The service account can now list Auth users itself, so the export carries its own auth list (40 users, fresher than the 38 in `firebase-users.json`, with the same identities).
- **Hosted project emptied first:** one Google account had signed in on 3031 at 01:03 UTC, before the load. It was a legacy Google user, and the load would have made a second account for them. It was deleted with the Auth admin API (its profile, consent and push device went with it).
- **Load and verify:** first load rolled back on `dog_photos`. The hosted server runs with `extra_float_digits = 0` (from its configuration file), so `real[]` read back with 6 digits and the hashes differed. The stored values were exact. `check()` now reads `embedding::float8[]`, which is exact at any setting. Second load: users 40 (32 guests; identities apple 3, google 4, email 1), profiles 28, consents 9, dogs 10, dog_photos 27 (25 with an embedding), map_pins 10, comments 1, scores 5, meets 1, adds 8, scan_receipts 1, scan_confirmations 6, storage objects 27, no orphans. `verify` is clean.
- **berry on Supabase:** `snoutbook/compose.override.yaml` is a link to `compose.supabase.yaml`, and `berry`'s `dc()` now layers that file when it exists. The runbook's `COMPOSE_FILE` in `.env` would have gone into the shared `/srv/docker/.env` and every stack. `berry snap` was run before and after. `healthz` is ok, with `indexSize` 25.
- **Upkeep:** the `snoutbook-upkeep.timer` runs on berry (`UPKEEP_LIVE=false`; a first pass ran with 0 reports, 0 signups, 0 purges and 0 drafts). The Modal `snoutbook-upkeep` app is stopped. Modal `snoutbook-ai` is still deployed for old builds.
- **Privacy policy:** `site/privacy.html`, dated 10 December 2026, follows the drafts' § 1.1, 1.3 and 1.4 (Supabase; Firebase as a frozen copy until 9 January 2027; Resend signup notices; clause 5.10 on notifications; APNs). Draft § 1.2 is held back while Modal `snoutbook-ai` runs: the Modal entry now says the fallback serves only App versions released before 10 December 2026, and 7.2 is unchanged. Both go when the app is stopped.

## Open

- 2 body photos (registered 2026-11-22 and 11-29) never had an embedding in Firestore, so no scan finds them, on either backend. `scripts/backfill_embeddings.py` is Firebase-only; a Supabase backfill (`SupabaseAdminStore.iter_indexable_photos` exists) is a follow-up.
- The app reads embeddings in `supa/store.py` as text, so on hosted they arrive with 6 significant digits. That changes cosine scores by about 1e-6. Reading `::float8[]` there too would remove it; it is not urgent.
- Not done, by order: announcing 3031, external review, and stopping Modal `snoutbook-ai`.
