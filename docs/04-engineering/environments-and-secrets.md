# Environments & Secrets

> **Purpose:** Defines the dev/prod environment split, every configuration value, and the rules for handling secrets.
> **Class:** Stable (rules) / Living (tables) · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Architecture Overview § Environments](../02-architecture/overview.md#environments) · [Security](../02-architecture/security.md) · [Deployment](../06-operations/deployment.md)

## Environments

| | **dev** | **prod** |
|---|---|---|
| Firebase project | `pawid-app-dev2` | `pawid-app-prod2` |
| Data | Disposable; wipe freely | Real from M3 pilot onward; never wiped |
| AI service | Local `uvicorn` (default) or `pawid-ai-dev` Cloud Run | `pawid-ai` Cloud Run, `asia-south1` |
| App flavor | `dev` (points at dev project + local/dev service URL) | `prod` |
| Rules/indexes | Deployed from repo first | Deployed from repo only after dev verification |

Two real Firebase projects — not one project with name prefixes — so quota, rules, and data isolation are structural ([Backend](../02-architecture/backend.md#environments)). Flutter flavors (`--dart-define=ENV=dev|prod`) select Firebase options + AI base URL at build time; the wiring is an F-001 task using `flutterfire configure` per project.

## Configuration inventory

### Flutter app (dart-define / generated options)

| Key | dev | prod |
|---|---|---|
| `ENV` | `dev` | `prod` |
| Firebase options | `firebase_options.dart` | `firebase_options_prod.dart` |
| `AI_BASE_URL` | **optional override.** Defaults to the Pi on berry, `https://ai.snoutbook.in` ([ADR-0032](../02-architecture/decisions/ADR-0032-ai-service-on-berry.md)). Pass it for a laptop-hosted service (`http://<dev-box-LAN-IP>:8000`), an Android emulator (`http://10.0.2.2:8000`), or a candidate revision; on its own it turns the fallback off | **optional override.** Defaults to the prod Cloud Run service |
| `AI_FALLBACK_URL` | **optional override.** Defaults to Modal. Requests go here when `AI_BASE_URL` gives a connection error, a timeout or a 5xx (the Pi's 503 when it steps aside for Minecraft included); a 4xx is a real answer. `POST /v1/meets` falls back only on a connection error or a 503, never after a timeout or a 500 (the Pi may have committed it). A failed primary is skipped for 60 s or its `Retry-After` (`core/env/ai_backend_chooser.dart`) | none: the Pi holds a dev-project key only |

**`ENV` selects a whole environment — Firebase project *and* AI service — from one define.** Both halves live in `core/env/app_env.dart` (`firebaseOptionsFor`, `defaultAiBaseUrlFor`, `defaultAiFallbackUrlFor`), and `AppEnv.fromName` resolves anything unrecognised to `dev`, so a typo lands on the disposable project rather than on prod.

That totality is not cosmetic. `AI_BASE_URL` used to be *required*, on the reasoning that a laptop-hosted service has no stable address and therefore "no safe default" — sound while the service only ran on a dev box, and false once both environments had permanent Cloud Run URLs. In the gap between those two facts, a prod build with `ENV` set and `AI_BASE_URL` unset registered a real dog into prod Firestore and then failed every scan: a **half-switched environment**, which is worse than an unswitched one because it works far enough to write real user data before it breaks. See [BUG-033](../07-tracking/bugs.md). Pinned by `app/test/env_firebase_selection_test.dart`.

### AI service (env vars; full defaults in `ai-service/.env.example`)

| Var | Purpose | Notes |
|---|---|---|
| `ENV` | `dev` \| `prod` | gates log verbosity |
| `GOOGLE_APPLICATION_CREDENTIALS` | local dev only — path to dev service-account key | **absent on Cloud Run** (ambient identity) |
| `FIREBASE_PROJECT_ID` | which project Admin SDK targets | must match the token audience it verifies |
| `ACTIVE_EMBEDDER` / `ACTIVE_DETECTOR` / `ACTIVE_BREED` | modelIds ([Model Registry](../03-ai/model-registry.md)) | changing = pipelineVersion bump |
| `BAND_HIGH` / `BAND_MID` / `MARGIN_MIN` / `W_BREED` / `W_GEO` | [band policy + soft weights](../03-ai/confidence-and-matching.md) | changes require decision-log line |
| `GATE_*` | quality-gate thresholds | ditto |
| `RATE_LIMIT_PER_UID` | per-user analyze calls/min | abuse valve ([Security](../02-architecture/security.md#abuse-cases-considered-v1-answers)) |
| `HEALTH_DETAIL_KEY` | **secret** (berry `.env`, never compose or git). With `AUTH_ENABLED=true`, `GET /v1/healthz` shows its details only to `X-Health-Key: <this>` | empty = only `{"status":"ok"}` or the 503 for everyone (security review M10) |
| `INDEX_TTL_SECONDS` | how stale one instance's FAISS index may be before a scan re-reads it from Firestore (default 120; 0 = never) | [BUG-010](../07-tracking/bugs.md) mitigation. Bounds staleness, does **not** make a process-local index correct under autoscaling — pair it with `--max-instances 1` |

`config.py` reads env with sane dev defaults; **prod values live in the Cloud Run service definition** (set at deploy — [Deployment](../06-operations/deployment.md)), so prod config is inspectable via `gcloud`, not scattered.

## Secrets rules

1. **Inventory is deliberately tiny:** the only true secret is the **dev service-account key** for local runs. Cloud Run uses ambient identity (no key exists for prod); the app contains no secrets (Firebase client config is public-by-design; abuse is contained by security rules + App Check later if needed).
2. Secrets never enter git — `.gitignore` blocks `.env` and `*service-account*.json` patterns; `.env.example` documents shape with dummy values.
3. Secrets never appear in logs, error messages, or docs. A leaked key = rotate immediately (IAM console), then decision-log the incident.
4. New secret ⇒ row in the table above + `.env.example` entry + storage decision (env var vs. Secret Manager — Secret Manager becomes mandatory at the first *third-party* API key).

## Local development matrix (Windows dev + Mac for iOS)

| Task | Needs |
|---|---|
| App UI work | **Primary:** Mac + Xcode → physical iPhone, dev flavor ([ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)). **Secondary:** Android emulator smoke from Windows. Live `pawid-app-dev` is fine (disposable) |
| Rules testing | Firebase emulator suite (`firebase emulators:start`) on Windows — required for rules tests ([Testing Strategy](testing-strategy.md#firebase-security-rules)) |
| AI service work | Python venv + `uvicorn app.main:app --reload` on Windows; dev key via `GOOGLE_APPLICATION_CREDENTIALS`; models download on first run to a local cache dir (from M2) |
| End-to-end scan (app→service→Firebase) | All of the above; the iPhone reaches the Windows-hosted service by its LAN IP (same network, port 8000 open), the Android emulator via `10.0.2.2` |

Setup steps live in [Onboarding](onboarding.md).
