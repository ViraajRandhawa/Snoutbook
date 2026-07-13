# F-007: AI Service Foundation & Deployment

> **Purpose:** Specifies the production-shaped AI service shell — auth, contract skeleton, container, Cloud Run — that the pipeline features plug into.
> **Class:** Living · **Status:** Planned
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

- [ ] **F007-T1** — Auth dependency: Firebase ID-token verification (`UNAUTHENTICATED` envelope on failure); dev-mode toggle for local testing documented in `.env.example` *(M)*
- [ ] **F007-T2** — Contract skeleton: `/v1/analyze`, `/v1/dogs/…/index` (POST/DELETE), `/healthz` — full Pydantic request/response models mirroring the spec; stub implementations returning shaped fakes behind a `STUB_PIPELINE` flag *(M)*
- [ ] **F007-T3** — Error architecture: typed exceptions → envelope handler; catch-all with requestId; structured JSON logging per [Errors & Logging](../../04-engineering/errors-and-logging.md#ai-service-logging) *(S)*
- [ ] **F007-T4** — Firebase admin layer: Storage fetch, Firestore photo-doc writes, collection-group embedding query (used by F-010's rebuild) *(M)*
- [ ] **F007-T5** — Dockerfile: python-slim, CPU torch index, weights-download build stage (cache-friendly layers); image runs locally via `docker run` *(M)*
- [ ] **F007-T6** — Cloud Run deploy (dev): service account, env config, health check on `/healthz`; deploy steps recorded in [Deployment](../../06-operations/deployment.md) as they're proven *(M)*
- [ ] **F007-T7** — API tests: every endpoint × auth failure × envelope shape, against stubs ([Testing Strategy](../../04-engineering/testing-strategy.md#ai-service-ai-servicetests)) *(M)*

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
