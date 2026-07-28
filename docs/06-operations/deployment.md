# Deployment

> **Purpose:** Defines how each component ships — app builds and distribution, AI service deploys, Firebase config — and how to roll back.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Environments & Secrets](../04-engineering/environments-and-secrets.md) · [Release Checklist](release-checklist.md) · [ADR-0013](../02-architecture/decisions/ADR-0013-cloud-run-hosting.md)

Three independently deployable things, three cadences: **Firebase config** (rules/indexes — minutes, whenever they change), **AI service** (container — per pipeline change), **app** (builds to devices/stores — slowest, most ceremonial). Commands below are the blueprint; F-007/M5 tasks replace them with proven reality as they execute — a stale command in this doc is a bug.

## Firebase configuration

Rules and indexes live in the repo (`firebase/` directory: `firestore.rules`, `storage.rules`, `firestore.indexes.json`, `firebase.json`) and deploy via CLI — the console is for *reading*, never writing config (console-made changes are undocumented drift):

```powershell
firebase deploy --only firestore:rules,storage,firestore:indexes --project pawid-app-dev2
# verify on dev (emulator tests + manual), then:
firebase deploy --only firestore:rules,storage,firestore:indexes --project pawid-app-prod2
```

**Rollback:** rules are versioned in git — redeploy the previous commit's files. **Order rule:** rules deploy *before* any app build that depends on them.

## AI service (Cloud Run)

The container is defined by `ai-service/Dockerfile` (+ `.dockerignore`) as of F-007 (2026-07-18): python-slim, runtime deps from `requirements.txt`, CPU torch wheel index pre-wired for the F-008/F-010 model stack, a documented weights-bake seam, non-root, `$PORT`-bound. The commands below remain **unproven blueprints** — the first real `gcloud builds submit` / `gcloud run deploy` (F007-T6, owner credentials) replaces them with the exact working invocation and confirms AC1–AC3.

```powershell
# from ai-service/ — build + deploy dev
gcloud builds submit --tag asia-south1-docker.pkg.dev/<project>/pawid/ai-service:<gitsha>
gcloud run deploy pawid-ai-dev --image ...:<gitsha> --region asia-south1 `
  --memory 4Gi --cpu 2 --concurrency 4 --min-instances 0 --max-instances 1 `
  --set-env-vars ENV=dev,FIREBASE_PROJECT_ID=pawid-app-dev2,STUB_PIPELINE=true,ACTIVE_EMBEDDER=...  # full set: environments-and-secrets.md
```

> **`--max-instances 1` is load-bearing, not tuning** ([BUG-010](../07-tracking/bugs.md)). The FAISS index lives in one process's memory and is derived from Firestore, but nothing reconciles it except a rebuild at boot and, since 2026-07-28, an `INDEX_TTL_SECONDS` re-read. Under the default autoscaling (`maxScale=10`) a dog registered on instance A was invisible to the other nine until they happened to cold-start — which presents as *recognition that works sometimes*, the symptom most likely to be misattributed to the embedder. One instance makes today's design actually correct; it caps throughput, which at pilot scale costs nothing. **Remove this flag only together with a shared-index design and an [ADR-0007](../02-architecture/decisions/ADR-0007-faiss-firestore-canonical.md) amendment.**

- **The service must allow unauthenticated invocations** (`gcloud run services add-iam-policy-binding ... --member=allUsers --role=roles/run.invoker`), not IAM-locked. The app authenticates callers via Firebase ID tokens at the application layer (`AUTH_ENABLED=true`); a mobile client can't also present a GCP IAM identity token in the same `Authorization` header, so an IAM-locked service is unreachable by the app itself. App-layer auth + `RATE_LIMIT_PER_UID` are the real access control here, not network privacy.
- Images tagged with the **git SHA** — a running revision is always traceable to a commit; `pipelineVersion` in responses confirms it end-to-end.
- Pre-deploy gate: smoke suite green (`pytest -m slow`), then post-deploy `/healthz` check (status, `indexSize` sane, expected `modelIds`).
- **Post-deploy security check (added 2026-07-28):** re-run session 002's non-destructive probe — mint a throwaway anonymous token and `POST`/`DELETE` `/v1/dogs/<someone-elses-dogId>/photos/probe/index`. Both must answer **404**. They answered 404-after-doing-the-work and `200 {"removed":true}` respectively before [BUG-009](../07-tracking/bugs.md) was fixed, and a green test suite did not notice, because the hole was in what the route *didn't* do. Repro detail is in the [devlog](../07-tracking/devlog/2026-07-27-002-bug-hunt-sixteen-findings.md).
- Prod service (`pawid-ai`) deploys only via the [Release Checklist](release-checklist.md) or a logged hotfix.
- **Rollback = Cloud Run traffic shift** to the previous revision (`gcloud run services update-traffic pawid-ai --to-revisions <rev>=100`) — instant, because the index rebuilds from Firestore on any revision's boot ([ADR-0007](../02-architecture/decisions/ADR-0007-faiss-firestore-canonical.md)).
- **Config-only change** (thresholds, weights): `gcloud run services update --set-env-vars ...` — new revision, no build; decision-log line required ([Confidence & Matching](../03-ai/confidence-and-matching.md)).
- Demo/pilot windows: temporarily `--min-instances 1` (kill the cold start); revert after — it's the budget's biggest lever ([Costs](costs.md)).

## Flutter app

| Channel | What | How |
|---|---|---|
| Dev | debug/profile on device/emulator | `flutter run --dart-define=ENV=dev` |
| Testers (M5+) | signed release AAB/APK, prod flavor | `flutter build appbundle --dart-define=ENV=prod` → Play **internal testing** track (fallback: direct APK — India-pragmatic) |
| Testers — iOS (M5+) | signed IPA, prod flavor, built on Mac | `flutter build ipa --dart-define=ENV=prod` → TestFlight; distribution timing per [Q-007](../07-tracking/open-questions.md) |
| Release (V1) | Play production | via [Release Checklist](release-checklist.md) only |

- Signing: upload keystore generated at M5, stored **outside the repo**, fingerprints registered with Firebase; `key.properties` gitignored.
- Version bump procedure per [ADR-0015](../02-architecture/decisions/ADR-0015-versioning-scheme.md): `pubspec.yaml` version + monotonic `versionCode`, tagged.
- **Rollback:** mobile can't un-ship — Play staged rollout (halt at low %) is the containment; server-side levers (service rollback, config) are the fast fixes. Design consequence: anything likely to need tuning lives server-side ([ADR-0010](../02-architecture/decisions/ADR-0010-confidence-bands.md) did exactly this).

## Breed content

`python scripts/seed_breeds.py --project pawid-app-dev2` → in-app review → `--project pawid-app-prod2` ([Breed Knowledge Base § seeding](../03-ai/breed-knowledge-base.md#seeding-pipeline-f-012-task)). Idempotent; content rollback = git revert + reseed.

## Deploy log

Prod-affecting deploys (service revisions, rules, store submissions) get a devlog mention; store submissions additionally get a decision-log line (they're irreversible-ish events).
