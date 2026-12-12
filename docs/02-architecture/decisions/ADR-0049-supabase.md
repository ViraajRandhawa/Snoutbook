# ADR-0049: Move the backend from Firebase to Supabase (free plan)

> **Purpose:** Records why Snoutbook's data, sign-in, photos and upkeep move off Firebase/Google Cloud to one Supabase project on the free plan, and the shape the move takes.
> **Class:** Permanent · **Status:** Proposed · **Supersedes:** on acceptance, [ADR-0004](ADR-0004-firebase-backend.md), the Firestore half of [ADR-0007](ADR-0007-faiss-firestore-canonical.md), and the Firestore-rules enforcement of the ADRs that name `firestore.rules`; their product decisions stand
> **Up:** [ADR Index](README.md) · **Related:** [Data Model](../data-model.md) · [Costs](../../06-operations/costs.md) · `supabase/` · plan: `~/agent-teams/teams/Snoutbook/review/supabase-plan.md` (berry)

## Context

Vortex, 2026-12-09: "let's move to supabase and try migrating as many things over as you can", then push "away from google". The goal is an app that **cannot bill anyone**. Firebase on Blaze bills on use, and the Google Cloud project behind it holds a card. Supabase's free plan has hard quotas: over one, the org is first warned, then restricted (read-only, then HTTP 402) until the next cycle. It is never billed.

Snoutbook's data is tiny (2026-12-09: 28 users, 10 dogs, 26 photos). The binding free-plan limit is Storage, 1 GB, which holds about 1,600 dogs at today's photo size.

## Decision

1. **One Supabase project `snoutbook`, free plan, region ap-south-1** (Mumbai, as the DPDP-written Privacy Policy says). No card, no add-ons, the spend cap on.
2. **Postgres replaces Firestore** (`supabase/migrations/`). Reads are row level security. Simple owner writes go direct, guarded by column grants, CHECKs and triggers (server times, daily caps). Every write that was one Firestore batch or transaction is a `SECURITY DEFINER` function: `register_dog`, `add_dog_photo`, `submit_pick`, `set_new_dog`, `review_confirmation`, `delete_my_account`. Service-only tables have no client grants. Ids stay text, except people, who are `auth.users` uuids (`profiles.legacy_uid` keeps the Firebase uid for the move).
3. **Photos move from inline base64 to a Storage bucket** `dog-photos` (`<dogId>/<photoId>.jpg`, public, immutable, JPEG ≤ 700 KB). Uploads are allowed only into a new or own dog, 60 a day per person, and only while the project is under **our cap of 85 % of 1 GiB**. Past the cap, uploads stop and the rest of the app keeps working, so the free plan's org-wide restriction is never reached. The hero thumbnail stays inline.
4. **Supabase Auth replaces Firebase Auth**: Apple, email and anonymous guests (Google per Q2 of the plan). Admin is `app_metadata.admin`.
5. **pg_cron runs the SQL-only upkeep** (expiry of receipts and answers, the daily sweep, the storage watch). Jobs that send email or delete Storage objects run in the AI service on berry: `python -m app.admin.supa.upkeep all` every 30 min from a user timer (`deploy/berry/supabase-upkeep/`), doing the report and signup emails through Resend, the purge of dogs a report held back (`erase_dog`), and draft photos older than 24 h. Deletes are dry runs until `UPKEEP_LIVE=true`. Account leftovers need no job (foreign keys cascade from `auth.users`), nor does the score recount (the `board_*` functions write points in the same transaction as the meet or add). The Modal upkeep app is retired at cutover.
6. **Push leaves FCM**: iOS through APNs directly from berry (`push_devices`, `push_cells`); Android later, through FCM on a fresh Spark project with no billing account, or a non-Google option.
7. **Behind switches until cutover**: the AI service has `BACKEND=firebase|supabase` (secrets as files, `deploy/berry/compose.supabase.yaml`; the index follows a `change_log` table by polling instead of Firestore listeners) and the app has a build-time define. Live Firebase is read-only to this work until the cutover runbook runs. In the app (`--dart-define=BACKEND=supabase`, `SUPABASE_URL`, `SUPABASE_ANON_KEY`; `lib/core/env/backend.dart`), every repository provider picks its Supabase implementation (`lib/data/supabase/`) and main() initializes no Firebase. Rows map onto the Firestore documents' shape, so each model keeps one mapper. Live lists re-read on Realtime `postgres_changes`, which applies RLS. Google sign-in is the browser OAuth flow; Apple is native with a nonce. On iOS, push goes straight through APNs: `ios/Runner/ApnsPlugin.swift` gives the app the device token, `save_push_device` stores it, and a topic becomes a `push_cells` row. Android has no push in the Supabase build.
8. **Moving the data and the people** (phase 4): `python -m app.admin.supa.migrate export|plan|load|verify` copies Firestore (read-only export) into Postgres in one transaction, photos into Storage first, and checks a count and a sha256 per table before it commits. Every Firebase uid becomes a fixed `uuid5` `auth.users` placeholder carrying `legacy_uid`; Apple, Google and email users get their identity rows from the Auth export, and anyone else (guests above all) claims theirs from the cutover build through `POST /v1/migrate/claim`, which checks the old Firebase ID token against Google's public certificates and runs `claim_legacy_account`. The steps, the read-only Firestore rules and the rollback are the [cutover runbook](../../06-operations/supabase-cutover.md).

## Alternatives considered

- **Stay on Firebase Spark.** Firestore and Storage on Spark need no card, but Storage for new projects now requires Blaze, and the deployed rules, Modal jobs and the GCP project still sit on a billing account.
- **Self-host Supabase or Postgres on berry.** No bill, but a microSD Pi on Wi-Fi as the only database for a public app is a reliability and SD-wear risk (CLAUDE.md). Backups go to berry instead.
- **Pocketbase or Appwrite Cloud.** Smaller free tiers and no Postgres RLS. Supabase's free plan covers every feature used (auth with anonymous sign-ins, RLS, Storage, pg_cron, Edge Functions).

## Consequences

- **The free plan has no backups.** A nightly gated `pg_dump` to berry covers this (phase 4).
- **A free project pauses after a week without requests.** The live app and the AI service's health check keep it awake.
- **Photos must shrink** (plan Q3: 1024 px, q70, at most 3 a dog) for 1 GB to last. The storage watch warns at 70 % of our cap.
- The legacy yes/no confirmation path (pre-pick) is not carried over: AI matching is off, and only the pick path is written.
- `firestore.rules` tests (`tools/rules_suite.js`) have a counterpart in `supabase/tests/` (pgTAP, `.github/workflows/db.yml`).
