# Devlog 2026-07-23-001: GCP/Firebase account migration

> **Purpose:** Records development session 001 of 2026-07-23.
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [Environments & Secrets](../../04-engineering/environments-and-secrets.md), [Deployment](../../06-operations/deployment.md), [TD-MIGRATION-AUTH](../tech-debt.md)

| Field | Value |
|---|---|
| **Date** | 2026-07-23 |
| **Session objective** | Move all GCP/Firebase infrastructure to a new Google account and get the repo pointed at the new projects |
| **Time spent** | ~1h |
| **Overall project progress** | M1 code-complete; M2 pipeline merged — unchanged by this session (pure infra move) |
| **Confidence level** | High — CLI-driven steps verified directly (Firestore created, rules deployed, apps registered); Medium on console-only steps (auth providers, billing) since those can't be verified from an agent shell |

## Tasks completed

- Owner switched `gcloud`/`firebase` CLI login from `viraajrandhawa27@gmail.com` to `defectivevortex@gmail.com`
- Created GCP projects `pawid-app-dev2` and `pawid-app-prod2` (old bare `pawid-app-dev`/`pawid-app-prod` IDs are globally taken, can't be reused on the new account)
- Attached Firebase to both (`firebase projects:addfirebase`)
- Enabled Firestore (native mode, `asia-south1`), Storage, and Identity Toolkit APIs on both
- Registered Android (`com.pawid.pawid`), iOS (`com.pawid.pawid`), and Web apps on both projects
- Ran `flutterfire configure` for dev — regenerated `app/lib/firebase_options.dart`, `app/android/app/google-services.json`; manually pulled `app/ios/Runner/GoogleService-Info.plist` via `firebase apps:sdkconfig` (flutterfire's own iOS write didn't land this run — worth retrying `flutterfire configure` standalone next session to see if it's reproducible)
- Wrote root `.firebaserc` with `dev`/`prod` aliases pointing at the new IDs; deleted the old stray untracked `.firebaserc` (never committed) and a misplaced root-level `GoogleService-Info.plist` (old account's, wrong path)
- Deployed `firestore.rules` + `firestore.indexes.json` to both new projects
- Created a dedicated `ai-service-dev` service account on `pawid-app-dev2` (`roles/datastore.user`, `roles/firebase.sdkAdminServiceAgent`, `roles/storage.objectAdmin`), downloaded its key to `%USERPROFILE%\keys\pawid-app-dev2.json` (outside the repo)
- Created `ai-service/.env` from `.env.example` pointed at the new project + key
- Updated project-ID references in canonical docs: `environments-and-secrets.md`, `overview.md`, `backend.md`, `deployment.md`, `onboarding.md`, `ai-service/.env.example`
- Added decision-log entry; added `TD-MIGRATION-AUTH`; refreshed dashboard (toolchain, blockers, next actions)

## Features progressed

None — infrastructure-only session, no feature code touched.

## Architecture changes

None to canonical architecture; project *identity* changed (IDs, owning account), not structure — dev/prod stay two separate Firebase projects with identical shape ([ADR-0004](../../02-architecture/decisions/ADR-0004-firebase-backend.md) unaffected).

## Files modified

- `.firebaserc` (rewritten), `ai-service/.env` (new, gitignored), `ai-service/.env.example`
- `app/lib/firebase_options.dart`, `app/android/app/google-services.json`, `app/ios/Runner/GoogleService-Info.plist` (all regenerated, gitignored except the dart file)
- Docs: `docs/04-engineering/environments-and-secrets.md`, `docs/04-engineering/onboarding.md`, `docs/02-architecture/overview.md`, `docs/02-architecture/backend.md`, `docs/06-operations/deployment.md`, `docs/07-tracking/decision-log.md`, `docs/07-tracking/tech-debt.md`, `docs/07-tracking/dashboard.md`
- Deleted: stray root `.firebaserc` and `GoogleService-Info.plist` (untracked debris, old account)

## Problems encountered → solutions

- **Problem:** `gcloud projects create pawid-app-dev` failed — project ID globally taken (by the old account's own project). → **Solution:** used `pawid-app-dev2`/`pawid-app-prod2` instead; documented everywhere the old IDs appeared as forward-looking reference (left historical devlog/feature-doc entries untouched — they truthfully describe what happened against the old project).
- **Problem:** `flutterfire configure --platforms=android,ios,web --yes` registered all three apps and wrote `google-services.json` + `firebase_options.dart`, but silently did not write `GoogleService-Info.plist` for iOS this run. → **Solution/workaround:** fetched it directly with `firebase apps:sdkconfig IOS <appId> --out ios/Runner/GoogleService-Info.plist`. Not filed as a bug since it's an upstream CLI tool, not our code — flagged as worth re-testing standalone if it recurs.
- **Problem:** `gcloud firestore databases create` failed first try — Firestore API not enabled yet on a brand-new project. → **Solution:** `gcloud services enable firestore.googleapis.com` first, then retried successfully.
- **Problem:** the working directory silently persisted at `app/` across tool calls after an earlier `cd app && ...` command, causing a `.firebaserc` written with a relative path to nearly land in the wrong place. → **Solution:** switched to explicit absolute-path `cd`s for the rest of the session and verified every write location before trusting it.

## Architectural decisions

- Decision-log row added 2026-07-23 (see link above) / no ADR — this is an operational/account change, not an architectural one.

## Lessons learned

- `flutterfire configure`'s non-interactive iOS output isn't fully trustworthy yet — always verify `ios/Runner/GoogleService-Info.plist` actually landed (check `PROJECT_ID` inside it) after running it, and have `firebase apps:sdkconfig` ready as a fallback.
- Console-only steps (enabling Auth sign-in providers, linking billing, registering OAuth SHA fingerprints) can't be done from an agent shell no matter which account is active — these are the actual bottleneck on any Firebase project bring-up, CLI automation only gets you to the doorstep.

## Technical debt

- **Created:** TD-MIGRATION-AUTH — new projects need Auth providers enabled + Google Sign-In SHA fingerprints registered in console before sign-in works
- **Resolved:** none

## Current blockers

- Auth providers not yet enabled on `pawid-app-dev2` (owner action, console-only) — blocks any real sign-in testing
- Billing not linked on `pawid-app-dev2` (carried over from before the migration, now applies to the new project) — blocks Cloud Run deploy

## Next recommended actions

1. Enable Email/Password, Google, and Anonymous sign-in providers on `pawid-app-dev2` in the Firebase console, and register Android debug/release SHA-1/SHA-256 fingerprints for Google Sign-In
2. Run `flutter run --dart-define=ENV=dev` against the new project end-to-end (sign-in → register → chat) to confirm the migration actually works before doing any more real `field-v1` registrations
3. Once auth is confirmed, link billing on `pawid-app-dev2` and resume the Cloud Run deploy (F007-T6)

## Open questions raised

- none
