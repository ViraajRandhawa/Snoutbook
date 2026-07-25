# F-007: AI Service Foundation & Deployment

> **Purpose:** Specifies the production-shaped AI service shell — auth, contract skeleton, container, Cloud Run — that the pipeline features plug into.
> **Class:** Living · **Status:** In progress — auth, full contract, error envelope, structured logging, admin layer, Dockerfile all implemented & gate-green (2026-07-17); the **Cloud Run deploy (T6) is blocked on GCP credentials**
> **Milestone:** [M2](../milestones/M2-ai-core.md) · **Priority:** P1 · **Complexity:** M · **Type:** technical
> **Up:** [Feature Index](README.md) · **Related:** [API Spec](../../02-architecture/api-spec.md) · [ADR-0013](../../02-architecture/decisions/ADR-0013-cloud-run-hosting.md) · [Environments & Secrets](../../04-engineering/environments-and-secrets.md)

## Purpose

Separate the *service* problems (auth, contract, container, deploy, logging) from the *model* problems (F-008/9/10) so each pipeline feature lands into a working, deployed shell instead of dragging infrastructure along. After F-007, "add a model" is a pure-Python task.

## User story

As the pipeline features, I want a deployed, authenticated, observable FastAPI service whose endpoints exist with stub responses, so that plugging in real models never involves touching infrastructure.

## Scope

**In:** F-001's skeleton grown to production shape — token-verification dependency, all [API-spec](../../02-architecture/api-spec.md) routes with typed Pydantic models (stub logic), error-envelope handler, structured logging, Dockerfile (CPU wheels, weights layer), Cloud Run deploy (dev), Firestore/Storage admin clients.
**Out:** real model inference (F-008/9/10), prod service deploy (M5 release checklist), rate limiting beyond a per-uid counter stub.

## Dependencies

- Requires: [F-001](F-001-project-scaffolding.md) (skeleton), Firebase projects
- Required by: [F-008](F-008-dog-detection.md), [F-009](F-009-breed-classification.md), [F-010](F-010-embedding-and-search.md), [F-011](F-011-scan-and-identify.md)

## UX references

None (service-side). Contract: [API Spec](../../02-architecture/api-spec.md).

## Tasks

- [x] **F007-T1** — Auth dependency: Firebase ID-token verification (`UNAUTHENTICATED` envelope on failure) + `AUTH_ENABLED` dev bypass, documented in `.env.example` (`app/deps.py`) *(M)*
- [x] **F007-T2** — Contract skeleton: `/v1/analyze`, `/v1/dogs/…/index` (POST/DELETE), `/healthz` — full Pydantic models mirroring the spec (`app/api/schemas.py`); `StubPipeline` returns shaped fakes behind `STUB_PIPELINE` *(M)*
- [x] **F007-T3** — Error architecture: typed exceptions → one envelope handler; catch-all with requestId; structured JSON request-summary logging (`app/errors.py`, `app/logging_config.py`) *(S)*
- [x] **F007-T4** — Firebase admin layer: Storage fetch, Firestore photo/dog writes, collection-group embedding query (`app/admin/firebase.py`); `InMemoryAdminStore` fake for offline runs/tests. Code-complete; exercised against real Firestore at deploy *(M)*
- [x] **F007-T5** — Dockerfile: python-slim, CPU torch wheel index, weights-bake build stage, cache-friendly layers (`ai-service/Dockerfile`). **`docker build`/`run` not executed this session** (no Docker daemon) — build proof owed *(M)*
- [x] **F007-T6** — Cloud Run deploy (dev): service account, env config, `/healthz` check; steps → [Deployment](../../06-operations/deployment.md). **2026-07-19: image built locally** (`pawid-ai-dev:latest`, weights baked in, boots correctly) — was blocked on billing. **Done 2026-07-23** on the migrated `pawid-app-dev2` project: billing linked (Blaze), image built via `gcloud builds submit` (no local Docker needed) and pushed to Artifact Registry, deployed to Cloud Run `asia-south1` (real models, `STUB_PIPELINE=false`), made public (`roles/run.invoker` → `allUsers` — required since the app authenticates via Firebase ID tokens, not GCP IAM). `/v1/healthz` confirmed green; a full `/v1/analyze` call with a real anonymous Firebase ID token through the public URL returned a correct real-model response (detection + breed + honest empty-index `band: low`). Hit and fixed [BUG-001](../../07-tracking/bugs.md) (missing Firestore collection-group index) along the way — first real deploy this project ever had, so that code path was previously unexercised *(M)*
- [x] **F007-T7** — API tests: every endpoint × auth failure × envelope shape, against the stub (`tests/test_analyze_contract.py`, `test_index_contract.py`) *(M)*

## Acceptance criteria

- [ ] AC1: Deployed dev URL: `/healthz` public-ok; `/v1/analyze` without token → 401 envelope; with a real user's token → 200 stub response matching the spec schema exactly.
- [ ] AC2: The same container image runs identically via local `docker run` (VM-fallback insurance, [ADR-0013](../../02-architecture/decisions/ADR-0013-cloud-run-hosting.md)).
- [ ] AC3: Request logs in Cloud Logging show the structured summary line with requestId + stage timings (stub timings).
- [ ] AC4: A malformed image upload → `INVALID_IMAGE` envelope, logged with traceback severity ERROR, service stays healthy.

## Definition of Done

Standard DoD + [Deployment](../../06-operations/deployment.md) updated with the *actual* proven deploy commands + feature index/M2 updated.

## Risks & mitigations

Torch image size / build times → CPU wheels + layer caching (T5 is specifically about layers) · Cloud Run request-size limits vs. 4 MB uploads → verified in AC (limit is 32 MB, fine — but *verified*, not assumed).

## Expected outcome

A deployed, contract-complete, observable service where F-008/9/10 replace stubs with models one at a time — each landing as a small, testable diff.
