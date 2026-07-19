# F-007: AI Service Foundation & Deployment

> **Purpose:** Specifies the production-shaped AI service shell — auth, contract skeleton, container, Cloud Run — that the pipeline features plug into.
> **Class:** Living · **Status:** Active — code complete 2026-07-18 (T1–T5, T7); T6 (Cloud Run deploy) + the deploy-gated ACs remain (owner credentials)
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

- [x] **F007-T1** — Auth dependency: Firebase ID-token verification (`UNAUTHENTICATED` envelope on failure); `AUTH_DISABLED` dev toggle (fails closed when `ENV=prod`) documented in `.env.example` — 2026-07-18 (`app/auth.py`, `test_auth.py`) *(M)*
- [x] **F007-T2** — Contract skeleton: `/v1/analyze`, `/v1/dogs/…/index` (POST/DELETE), `/healthz` — full Pydantic request/response models mirroring the spec (camelCase base); stub implementations behind `STUB_PIPELINE` returning the honest empty-index verdict — 2026-07-18 (`app/api/`, `app/pipeline/stub.py`) *(M)*
- [x] **F007-T3** — Error architecture: typed `ServiceError` hierarchy → one envelope-handler layer; catch-all → 500 `INTERNAL` + `X-Request-Id` + logged traceback; structured JSON logging with one per-request summary line — 2026-07-18 (`app/errors.py`, `app/logging_setup.py`, `test_errors.py`) *(S)*
- [x] **F007-T4** — Firebase admin layer (lazy-imported SDK): Storage fetch, Firestore photo-doc writes, `breedEstimate` write, collection-group embedding query for F-010's rebuild, pure `validate_storage_path` — 2026-07-18 (`app/firebase/admin.py`, `test_firebase_admin.py`, SDK faked) *(M)*
- [x] **F007-T5** — Dockerfile: python-slim, CPU torch wheel index wired for the F-008/F-010 model stack, documented weights build seam, `$PORT` bind, non-root, cache-friendly layers; `.dockerignore` — 2026-07-18. *Image build/`docker run` deferred to T6 (no Docker daemon in the dev container)* *(M)*
- [ ] **F007-T6** — Cloud Run deploy (dev): build the image, service account, env config, health check on `/healthz`; deploy steps recorded in [Deployment](../../06-operations/deployment.md) as they're proven — **owner action (credentials); also verifies AC1–AC3** *(M)*
- [x] **F007-T7** — API tests: every endpoint × auth failure × envelope shape, against stubs; 47 tests green (`ruff`/`mypy`/`pytest`) — 2026-07-18 *(M)*

## Acceptance criteria

- [~] AC1: `/v1/analyze` without token → 401 envelope; with auth → 200 stub matching the spec schema exactly — **verified via `TestClient`**; the *deployed dev URL* + `/healthz` public-ok awaits T6.
- [~] AC2: The container image runs identically via local `docker run` ([ADR-0013](../../02-architecture/decisions/ADR-0013-cloud-run-hosting.md)) — Dockerfile written + `uvicorn app.main:app` verified; the actual build awaits a Docker daemon (T6).
- [~] AC3: Structured summary line with requestId + stage timings emitted per request (stub timings) — **implemented + tested**; Cloud Logging confirmation awaits T6.
- [x] AC4: A malformed/absent image upload → `INVALID_IMAGE` envelope; an unexpected exception → 500 `INTERNAL` logged at ERROR with traceback; service stays healthy — 2026-07-18.

## Definition of Done

Standard DoD + [Deployment](../../06-operations/deployment.md) updated with the *actual* proven deploy commands + feature index/M2 updated.

## Risks & mitigations

Torch image size / build times → CPU wheels + layer caching (T5 is specifically about layers) · Cloud Run request-size limits vs. 4 MB uploads → verified in AC (limit is 32 MB, fine — but *verified*, not assumed).

## Expected outcome

A deployed, contract-complete, observable service where F-008/9/10 replace stubs with models one at a time — each landing as a small, testable diff.
