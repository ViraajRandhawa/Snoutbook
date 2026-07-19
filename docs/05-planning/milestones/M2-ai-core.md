# M2: AI Core

> **Purpose:** Defines milestone M2 — the deployed identification pipeline, model bake-offs decided by measurement, and the answer to the project's central technical question.
> **Class:** Living · **Status:** Planned
> **Up:** [Roadmap](../roadmap.md) · **Related:** [M1](M1-registration.md) · [M3](M3-scan-and-identify.md) · [AI Overview](../../03-ai/overview.md)

## Goal

Stand up the entire AI service — detection, breed estimation, embedding, FAISS search — deployed on Cloud Run, exercised through the [API contract](../../02-architecture/api-spec.md), and **measured on real Indian street dogs**. M2 exists to answer validation question VQ1: *can pretrained embeddings tell similar Indies apart?* This is the roadmap's kill-or-commit gate — a clear negative answer here is a successful (cheap) discovery that reroutes the plan.

## Implementation phases

1. **Phase 1 — Service on the ground:** [F-007](../features/F-007-ai-service-foundation.md) (FastAPI skeleton → auth → Docker → Cloud Run)
2. **Phase 2 — Eyes:** [F-008](../features/F-008-dog-detection.md) (detector + quality gate)
3. **Phase 3 — Judgment:** [F-010](../features/F-010-embedding-and-search.md) (embedder bake-off + FAISS + index lifecycle) — the milestone's heart
4. **Phase 4 — Description:** [F-009](../features/F-009-breed-classification.md) (classifier + Indie mapping) — after F-010; identity outranks description

## Features

| ID | Feature | Priority | Status |
|---|---|---|---|
| [F-007](../features/F-007-ai-service-foundation.md) | AI service foundation & deployment | P1 | In progress — built & gate-green; Cloud Run deploy pending GCP creds |
| [F-008](../features/F-008-dog-detection.md) | Dog detection & quality gate | P1 | In progress — built & verified; `field-v1` eval pending |
| [F-010](../features/F-010-embedding-and-search.md) | Visual embedding & vector search | P1 | In progress — built & verified; **bake-off (Q-003) pending `field-v1`** |
| [F-009](../features/F-009-breed-classification.md) | Breed classification | P2 | In progress — built & verified; Indie-recall eval (Q-004) pending |

**Progress (2026-07-17, merged to `main` 2026-07-19):** the entire pipeline — detect → gate → embed → breed →
FAISS search → band — is implemented behind the [API contract](../../02-architecture/api-spec.md)
and **verified end-to-end on real models** (`scripts/smoke_pipeline.py`): a real dog
photo indexes, self-matches top-1 at band `high`, breed classifies, in 735 ms warm
CPU. What remains for the M2 exit is **evidence, not machinery**: the `field-v1`
bake-off (owner photos) and the Cloud Run deploy (GCP creds). See [devlog 2026-07-17-001](../../07-tracking/devlog/2026-07-17-002-m2-ai-pipeline.md).

## Milestone-level work

- [ ] Build **`field-v1`** evaluation set: ~20 dogs × 3–5 photos, ≥ 60% Indies, multi-day/multi-angle ([Model Registry § evaluation sets](../../03-ai/model-registry.md#evaluation-sets)) — extends M1's dogfooding registrations
- [ ] Manual quality review of M1's collected **nose prints** (VQ4 / [ADR-0009](../../02-architecture/decisions/ADR-0009-nose-print-capture-now.md)); findings → [AI Roadmap nose track](../../03-ai/ai-roadmap.md#horizon-2--research-tracks-unproven-bounded-experiments)
- [ ] Local copy of active model weights archived ([Dependency Map build-time mitigation](../../08-reference/dependency-map.md#build-time-dependencies))
- [ ] CI minimum stood up (TD-001): analyze + tests on push
- [ ] Close [Q-003](../../07-tracking/open-questions.md) (embedder) and [Q-004](../../07-tracking/open-questions.md) (breed model) with registry numbers

## Exit criteria

- [ ] Deployed `pawid-ai-dev` Cloud Run service: `/v1/analyze` on a fresh street-dog photo returns breed top-3 + candidates in ≤ 3 s pipeline compute (warm)
- [ ] Cold start measured and ≤ 30 s including index rebuild ([ADR-0013](../../02-architecture/decisions/ADR-0013-cloud-run-hosting.md) budget)
- [ ] **Bake-off verdict on `field-v1` recorded in the [Model Registry](../../03-ai/model-registry.md):** leave-one-out top-1 ≥ 80% and hard-pair analysis published — or the negative result + roadmap consequence documented
- [ ] Indie recall ≥ 0.8 on breed display space (or mapping heuristic retuned + result recorded)
- [ ] M1-registered dogs indexed via `/index`; `/healthz` shows correct `indexSize`; kill + cold boot converges to identical index
- [ ] Devlog + dashboard current; tag `v0.2.0`

## Risks specific to this milestone

**R-004 (Indie separability) resolves here — by measurement, not hope.** Also: CPU latency blowing the 3 s budget (fallback: smaller input res, then smaller backbone); weight-license surprises during bake-off (registry license column is mandatory before evaluation, R-005).

## Out of scope for this milestone

Scan UX (M3) · threshold calibration beyond rough placement (M3, with scan data) · any fine-tuning (post-V1, [ADR-0006](../../02-architecture/decisions/ADR-0006-pretrained-models-only.md)).
