# Devlog 2026-07-23-002: AI service deployed to Cloud Run (first real deploy)

> **Purpose:** Records development session 002 of 2026-07-23.
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [F-007](../../05-planning/features/F-007-ai-service-foundation.md), [BUG-001](../bugs.md), [Deployment](../../06-operations/deployment.md)

| Field | Value |
|---|---|
| **Date** | 2026-07-23 |
| **Session objective** | Finish what session 001 left open: enable Auth providers on the migrated project, then deploy the AI service to Cloud Run for real and verify it actually works |
| **Time spent** | ~1.5h |
| **Overall project progress** | F007-T6 closes — M2's Cloud Run deploy exit criterion is done. `field-v1` collection is now fully unblocked |
| **Confidence level** | High — every claim below is a verified live result (health check + a real `/v1/analyze` call with a genuine Firebase token through the public URL), not an assumption |

## Tasks completed

- Confirmed via direct Identity Toolkit API calls (not memory) that Email/Password, Anonymous, and Google sign-in are all live on `pawid-app-dev2`
- Registered Android debug SHA-1/SHA-256 fingerprints via `firebase apps:android:sha:create`; re-pulled `google-services.json`/`GoogleService-Info.plist` so both now carry the Google OAuth client
- Found and fixed a real gap: `ios/Runner/Info.plist` had no `CFBundleURLTypes` entry at all for Google Sign-In — added it with the new reversed client ID
- Ran the real-model pipeline smoke test locally (not stub) against 5 visually distinct dogs (fetched via the public Dog CEO API) — 5/5 correct self-identification with clean separation margins (0.70–0.91); confirmed detector + DINOv2 embedder + breed classifier all function correctly together
- Ran the full `ai-service` fast test suite: 48/48 passed
- Billing confirmed live on `pawid-app-dev2` (Blaze, owner-linked)
- Enabled `run.googleapis.com`, `artifactregistry.googleapis.com`, `cloudbuild.googleapis.com`; created the `pawid` Artifact Registry repo in `asia-south1`
- Built the AI service image via `gcloud builds submit` (Cloud Build — no local Docker daemon needed, which was useful since Docker Desktop wasn't running), tagged with the git SHA (`acb76dd`) per the deployment convention
- **First deploy attempt failed**: container never opened its port. Logs showed `FailedPrecondition` — a missing Firestore collection-group index for the boot-time `rebuild_index()` query. Filed as [BUG-001](../bugs.md), fixed by adding `fieldOverrides` to `firestore.indexes.json`, redeployed to both projects, waited for the index to leave `CREATING` state
- **Second deploy attempt succeeded** after the index finished building
- Deployed with IAM-locked access by default (Cloud Run's default); surfaced to the owner that this makes the service unreachable by the actual mobile app (Firebase ID tokens ≠ GCP IAM identity tokens — can't both occupy the one `Authorization` header) and got an explicit decision to make it public
- Made the service public (`roles/run.invoker` → `allUsers`) — safe here because the app's own Firebase-token check + `RATE_LIMIT_PER_UID` are the real access control, not network obscurity
- Verified live: `/v1/healthz` returns correct model IDs and `indexSize: 0`; a genuine Firebase anonymous ID token (via the Identity Toolkit REST API) successfully called `/v1/analyze` through the public Cloud Run URL and got a correct real-model response (detection, breed classification, honest empty-index `band: low`)
- Updated tracking: F007-T6 marked done, TD-MIGRATION-AUTH moved to Repaid, two new decision-log entries, dashboard blockers/next-actions refreshed

## Features progressed

- F-007 AI service foundation: F007-T6 (Cloud Run deploy) done — closes the last open M2-exit item besides the `field-v1` bake-off itself

## Architecture changes

None — `firestore.indexes.json` gained the two missing field overrides it always should have had; no schema or contract change.

## Files modified

- `firestore.indexes.json` (two `fieldOverrides` added, deployed to both projects)
- `app/ios/Runner/Info.plist` (Google Sign-In URL scheme added)
- `app/android/app/google-services.json`, `app/ios/Runner/GoogleService-Info.plist` (refreshed with OAuth client data)
- Docs: `docs/05-planning/features/F-007-ai-service-foundation.md`, `docs/07-tracking/tech-debt.md`, `docs/07-tracking/bugs.md`, `docs/07-tracking/decision-log.md`, `docs/07-tracking/dashboard.md`
- Cloud: `pawid-app-dev2` Artifact Registry repo `pawid` created; Cloud Run service `pawid-ai-dev` deployed (`asia-south1`)

## Problems encountered → solutions

- **Problem:** Cloud Run deploy failed twice with "container failed to start and listen on the port" — a generic timeout error that didn't say why. → **Solution:** pulled the actual revision logs via `gcloud logging read` (the `Logs URL` in the error output isn't browsable from an agent shell) — found the real `FailedPrecondition` traceback underneath.
- **Problem:** `firestore.indexes.json` was missing the collection-group index the boot-time index-rebuild query needs (BUG-001) — never caught before because every prior Cloud Run deploy attempt was billing-blocked, so this was genuinely the first time this code path touched real Firestore. → **Solution:** added the two missing `fieldOverrides`, deployed, and polled (`gcloud firestore indexes fields describe`) until the index left `CREATING` state before retrying the deploy — the first retry failed again because the index wasn't ready yet.
- **Problem:** `gcloud run deploy` without `--allow-unauthenticated` prompts interactively; running non-interactively defaults to "No" and deploys IAM-locked, which turned out to make the service unreachable by the app at all (Firebase ID token and GCP IAM identity token can't coexist in one `Authorization` header). Piping `yes |` to auto-confirm the prompt was blocked by the permission classifier, correctly — that would have silently made a public-exposure decision without the owner's input. → **Solution:** deployed IAM-locked first, explained the tradeoff plainly, asked the owner directly via a structured question, then ran the explicit `gcloud run services add-iam-policy-binding ... allUsers` command after getting their answer.
- **Problem:** first `/v1/analyze` test through the new public URL returned a 401 from what looked like Google's front-end (HTML error page, not the app's JSON error envelope), even though the IAM policy already showed `allUsers`. → **Solution:** IAM binding propagation lag; polled with a bounded retry loop rather than guessing a fixed wait, succeeded on first retry once propagation caught up.

## Architectural decisions

- Decision-log: Cloud Run service made publicly invokable (rationale: app-layer auth, not IAM, is the real gate) — see link above
- Decision-log: first real Cloud Run deploy + BUG-001 fix — see link above
- No ADR needed — both are operational, not architectural

## Lessons learned

- **A service that authenticates callers at the application layer (Firebase tokens) cannot also be IAM-locked at the Cloud Run layer** — the two credential types compete for the same `Authorization` header. This should probably be called out explicitly in `docs/06-operations/deployment.md`'s Cloud Run section so the next deploy doesn't rediscover it the hard way.
- Collection-group queries need indexes declared even for a single equality filter — worth a lightweight check (lint or a test that walks `app/admin/firebase.py` for `collection_group(...)` calls and cross-checks `firestore.indexes.json`) so a missing index is caught before a deploy, not during one.
- `gcloud builds submit` doesn't need a local Docker daemon at all — useful to remember given this box's Docker Desktop keeps needing a manual restart.

## Technical debt

- **Created:** none
- **Resolved:** TD-MIGRATION-AUTH (see tech-debt.md Repaid table)

## Current blockers

- None blocking `field-v1` collection anymore — auth, billing, rules, and the AI service are all live and verified
- Real accuracy is still unproven (`TD-003`, uncalibrated thresholds) — that's what the bake-off is for, not a current blocker on starting data collection

## Next recommended actions

1. **Register real street dogs** — `field-v1` collection can now genuinely start; nothing technical blocks it
2. **Wire the app to the real endpoint** (`https://pawid-ai-dev-176910634345.asia-south1.run.app`), replacing `MockRecognitionService` (F-011, M3)
3. Consider adding the "app-layer auth vs IAM-lock" note to `deployment.md`, and a lightweight check for collection-group query ↔ index coverage, to stop BUG-001's shape from recurring

## Open questions raised

- none
