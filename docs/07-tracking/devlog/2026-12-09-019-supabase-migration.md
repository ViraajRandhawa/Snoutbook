# Devlog 2026-12-09-019: Firestore to Supabase, the migration and the cutover runbook

> **Purpose:** Records development session 019 of 2026-12-09 (Snoutbook 24, the Supabase move, phase 4).
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [ADR-0049](../../02-architecture/decisions/ADR-0049-supabase.md) · [Cutover runbook](../../06-operations/supabase-cutover.md)

| Field | Value |
|---|---|
| **Date** | 2026-12-09 |
| **Session objective** | Phase 4 of the Supabase move: a Firestore → Postgres script tested against a local database, a dry run on the live export, the claim path for guests and the cutover runbook. |
| **Time spent** | ~1 session (agent) |
| **Overall project progress** | Phases 1–4 are on `feat/supabase`, behind switches. The hosted project waits on the owner's access token. |
| **Confidence level** | Medium-high: the dry run on the real export loaded, reloaded identically and verified. Nothing hosted has run yet. |

## Tasks completed

- **`app.admin.supa.migrate`** (`export|plan|load|verify`):
  - It reads Firestore read-only into one JSON file, maps it onto the 18 tables and loads them in one transaction. Photos go to Storage first.
  - Before committing, it checks every foreign key and a count plus sha256 per table; any mismatch rolls the load back.
  - People become fixed `uuid5` placeholders in `auth.users`. With the Auth export, Apple, Google and email users also get identity rows.
  - Tests: unit tests, plus Postgres tests (load, reload, verify, claim, and a CHECK violation rolling everything back).
- **Dry run on the live export** (2026-12-09, local `postgres:16` under `heavy-run`):
  - Rows: 28 profiles, 10 dogs and 26 photos (24 with embeddings), with 0 rows skipped.
  - A second load gave identical output, and `verify` matched every table.
  - The export itself stays on berry (mode 600) and is not in the repo.
- **The claim:**
  - `claim_legacy_account` (migration `…0900_claim.sql`, pgTAP `06_claim.sql`) moves every row of a legacy uid to the new user. It returns -1 when the placeholder has its own sign-in.
  - `POST /v1/migrate/claim` checks the old Firebase ID token against Google's public certificates first ([api-spec](../../02-architecture/api-spec.md)).
- **Fix from phase 2:** the Supabase token check refused anonymous users, which would have locked every guest out. Guests are now accepted, as Firebase's `verify_id_token` accepted them.
- **`deploy/migrate/readonly_rules.py`** writes the cutover's read-only Firestore rules: reads stay unchanged and every write becomes `if false`. It is tested on the real rules (49 writes closed).
- **Docs:** the [cutover runbook](../../06-operations/supabase-cutover.md), ADR-0049 § 8 and a decision-log row.

## Open

- **Google sign-in** needs a Google Web OAuth client id and secret from Vortex (or Q2 drops Google). **Custom SMTP** (Resend) is needed before password-reset emails reach testers.
- **needs-Vortex:**
  - The Firebase Auth export, or an IAM grant so the export can list users. Without it, Apple and Google users claim like guests.
  - The APNs `.p8` key.
  - The Sign in with Apple key.

## Later the same session: the app's claim, three wrong ids, the legal drafts

- **The app's half of the claim** (`lib/data/supabase/legacy_claim.dart`, `CLAIM_FIREBASE`, on by default in the Supabase build):
  - Before the first screen, the app reads the Firebase account kept on the phone. An old guest is signed in anonymously and claimed straight away.
  - An Apple, Google or email account gets a note on the sign-in screen naming that sign-in.
  - Every Supabase sign-in runs the claim before it returns. A 409 `SIGN_IN_INSTEAD` signs out and fails the sign-in with `AuthFailureKind.useEarlierSignIn`.
  - Offline or a server error leaves the claim pending for the next launch.
  - Tests: `test/data/supabase/legacy_claim_test.dart`. They run in CI; berry has no Flutter.
- **A bundle id that is no app:** phases 2–3 used `com.pawid.app` for the APNs topic, the Apple client id and the OAuth return, and no URL scheme was registered for the return. As written, every push and every Apple and Google sign-in in the Supabase build would have failed.
  - All three now use `com.snoutbook.app`.
  - The return `com.snoutbook.app://login-callback` is registered in Info.plist, in an Android intent filter and in the auth allow list.
- **No Modal fallback in the Supabase build:** the Modal service reads Firestore and accepts only Firebase tokens, so falling back to it would have turned a busy berry into a 401 on every scan.
- **Legal drafts** ([supabase-legal-drafts.md](../../06-operations/store-submission/supabase-legal-drafts.md), not published):
  - Privacy policy: Supabase replaces Firebase, with Firebase kept for 30 days as a frozen copy. Modal and its fallback go. The Resend entry adds signup notices.
  - A new clause 5.10 on notifications, which the policy never mentioned.
  - No change to the terms or the App Privacy answers. The privacy manifest gets one comment, in the build that drops Firebase.
  - The APNs setup becomes key to berry instead of key to Firebase.
- `test_area_picks::test_not_name_needs_a_scan_id` fixed: the app's validation errors are the 400 envelope, and the test still expected 422.

## Evening: the hosted project

Vortex made the project on a new account (ref `lyjpasohztmhrnvsmomr`, ap-south-1, free plan). The old ref was never used in the repo. The details are in the [runbook](../../06-operations/supabase-cutover.md), § Before the window.

- **Free plan:** confirmed through the Management API, and the project has no add-ons.
- **Keys:** stored as files under `/srv/appdata/snoutbook-ai/supabase/`.
- **Database password:** set through the API, so `db-url` (the session pooler) is its only copy.
- **Migrations:** all nine applied and recorded the way the CLI records them.
- **pgTAP:** all 107 tests pass on the hosted database, against real pgTAP rather than berry's shim.
- **Auth:** email, anonymous and native Apple are on. Google waits for a Web OAuth client.
- **Smoke test:** an anonymous sign-in could read `dogs` through RLS, and the `dog-photos` bucket exists. The test user was deleted afterwards.
- **APNs:** Apple accepts the key, Key ID, Team ID and topic on both its production and sandbox servers. A made-up device token got `BadDeviceToken`, the only error left once the key, Key ID, Team ID and topic are all valid. The ids are in `/srv/docker/.env` for `compose.supabase.yaml`.
- **The cutover build:** `ios-testflight.yml` has a `backend` input. `supabase` adds the three defines from the `SUPABASE_URL` variable and the `SUPABASE_ANON_KEY` secret, and the build fails if either is missing.
- **Email:** Vortex saved a send-only Resend key as `resend-key`. Supabase now sends auth email through Resend's SMTP as "Snoutbook" `<no-reply@snoutbook.in>`, at up to 30 an hour. Test: a throwaway user with Vortex's address asked for a password reset. Supabase answered 200 and recorded `recovery_sent_at` (it answers 500 when SMTP fails), and the user was deleted. The upkeep mail's `SNOUTBOOK_MAIL_FROM` and `SNOUTBOOK_REPORTS_TO` are in `/srv/docker/.env`. Berry's running stack is unchanged: they are read only through `compose.supabase.yaml`.
- **One build (2026-12-10):** Vortex wants a single TestFlight build, the Supabase one.
  - Merged `build/round7` (#87, #89) into `feat/supabase`.
  - Ported #89 (the owner adds and removes photos):
    - `add_dog_photo` refuses a 6th gallery photo, and clients may no longer delete `dog_photos`.
    - `SupabasePhotoEraser` does the removal on berry, with the same key-photo and minimum-2 checks, then deletes the Storage objects.
    - The index drops the photo through `change_log`.
  - **Push on the Supabase build was missing:** the app only knew FCM. Added `ApnsPlugin.swift`, `SupabasePushRepository` and the `save_push_device` RPC.
    - The Swift code has not been compiled, because no PR job compiles iOS. The build on build day is its first compile.
  - CI now uploads the `pubspec.lock` it resolves, since berry has no Flutter.
  - The runbook has a "Build day, in order" section.
- **Google and the Auth export (2026-12-10):**
  - Google sign-in is on in Supabase, using Vortex's Web client.
  - `migrate --auth-export` reads the raw Identity Toolkit export (38 users) and leaves the password hashes out.
  - Apple (3) and Google (4) users and the one email user get identities. The email user resets their password.
  - The dry load reloads identically and verifies clean. The identity insert was also tried on hosted inside a rolled-back transaction.
  - Berry's account can now deploy rules, so the read-only rules are no longer blocked.
- **Round 7 on Supabase:**
  - #80: push caps and the name filter are ported (`push_take`, the shared name check, and the 9-cell and 10-device triggers).
  - #81: the guard email is Modal only, and the Supabase build has no Modal fallback. Signup emails carry counts and no names.
  - #82: report alerts, the purge and the sweep are ported (berry upkeep timer, `erase_dog`, pg_cron). Recount is not needed, because points are written in the same transaction.
  - #83: clients can only upload draft objects into their own dog's folder (700 KB, JPEG only).
  - #84: the flood flag is in `supa/upkeep.py`.
  - #85: the Modal deploy order no longer applies.
  - Gaps:
    - Android push.
    - The guard email has no counterpart. With no billing it is not needed.
