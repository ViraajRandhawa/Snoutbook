# F-010: Visual Embedding & Vector Search

> **Purpose:** Specifies the identity core — embedder bake-off, FAISS index with its full lifecycle, and the ranked-candidate output the product stands on.
> **Class:** Living · **Status:** In progress — embedder interface, FAISS lifecycle, search/aggregation/band, `/index`+`/analyze` real paths, and backfill all implemented & verified (2026-07-17); the **bake-off (T2, closes Q-003) is blocked on owner `field-v1` photos**. **2026-07-25:** first-ever real-device register→index→scan run surfaced that the app never actually called `/index` (BUG-005/006) and that scan/registration photos were processed by different pipelines, breaking match comparability even on a self-match (BUG-007) — both fixed; a real self-match now scores `topScore: 1, band: high`. The 2026-07-17 "verified" above was model-level smoke testing, not this app-integration path — worth remembering that distinction before trusting a "verified" claim on any layer this project hasn't actually run end-to-end
> **Milestone:** [M2](../milestones/M2-ai-core.md) · **Priority:** P1 · **Complexity:** L (bake-off + lifecycle are separable task groups) · **Type:** technical
> **Up:** [Feature Index](README.md) · **Related:** [Embedding & Search](../../03-ai/embedding-and-search.md) · [ADR-0007](../../02-architecture/decisions/ADR-0007-faiss-firestore-canonical.md) · [Q-003](../../07-tracking/open-questions.md)

## Purpose

The bet itself: one embedding space in which each dog is itself and no other. This feature selects the space by measurement (bake-off on real Indian street dogs), builds the search machinery around it, and produces the ranked candidates every scan verdict derives from. **VQ1 — the make-or-break validation question — is answered inside this feature.**

## User story

As the pipeline, I want any dog crop mapped to a vector and searched against every registered dog in milliseconds, so that a scan can rank who this probably is — reliably enough to build a product on.

## Scope

**In:** embedder candidates behind one interface, `field-v1` bake-off (protocol + verdict), FAISS `IndexFlatIP`+IDMap module with boot-rebuild/add/remove lifecycle, per-dog max aggregation, `/index` + `/analyze` real implementations, backfill script.
**Out:** soft-signal re-ranking weights + band tuning (M3 calibration; the *mechanism* ships here with weights at 0), ANN structures, fine-tuning.

## Dependencies

- Requires: [F-008](F-008-dog-detection.md) (crops), [F-007](F-007-ai-service-foundation.md) (admin layer), M1 dogs + `field-v1` set
- Required by: [F-011](F-011-scan-and-identify.md) — and the roadmap's continuation

## Tasks

- [x] **F010-T1** — Embedder interface + candidates, selectable by `ACTIVE_EMBEDDER`; deterministic preprocessing; L2-normalized output (`app/pipeline/embedding.py`). **Reworked 2026-07-26 ([BUG-008](../../07-tracking/bugs.md)):** "timm-canonical preprocessing" was the bug — its `Resize → CenterCrop` discarded whichever end of a non-square dog box was longer, making the embedding pose-dependent. Active embedder is now `dinov2-s-v2` (square crop from the gate → letterbox 224 → `concat(CLS, patch-mean)` → flip-averaged, 768-d, 42 ms/crop). MegaDescriptor **license verified 2026-07-26: CC-BY-NC-4.0 → permanently evaluation-only**, never shippable *(M)*
- [ ] **F010-T2** — **Bake-off on `field-v1`** per [protocol](../../03-ai/embedding-and-search.md#candidate-models-m2-bake-off-resolves-q-003): leave-one-out top-1, same/different-dog histograms, hard-pair table; verdict + numbers → registry; **close Q-003**. **Blocked on owner `field-v1` photos**; `scripts/smoke_pipeline.py` is the harness *(L — its own session)*
- [x] **F010-T3** — FAISS module: `IndexFlatIP` + IDMap, boot rebuild from the store's active-model iterator, idempotent add/remove, rebuild-duration + size logging (`app/search/index.py`, `app/service.py`) *(M)*
- [x] **F010-T4** — `/index` real path: Storage fetch → detect/crop → embed → Firestore write (vector + modelId + quality) → index add; idempotent re-index; DELETE path (`app/pipeline/real.py`) *(M)*
- [x] **F010-T5** — `/analyze` search path: embed query → top-K=20 → per-dog max aggregation → ranked candidates + band; soft-signal hooks in place, weights 0 (`app/pipeline/ranking.py`) *(M)*
- [x] **F010-T6** — Backfill script (`scripts/backfill_embeddings.py`): re-embed all body/face photos for the active model; idempotent; ready for M1's dogs and model swaps (runs at deploy — needs application-default creds) *(S)* — **first real execution 2026-07-26**, for the `dinov2-s-v2` swap; 3/3 photos re-embedded, `indexSize` 0 → 3. Fixed an import bug found only by running it: the documented `python scripts/backfill_embeddings.py` invocation had never worked
- [x] **F010-T? (new)** — Bake-off harness (`scripts/embedder_bakeoff.py`): runs the real detector → gate → embedder stages and the real band policy over any `<dogId>/photos` layout, reporting same-dog vs different-dog distributions, leave-one-out top-1, band outcomes and the [ADR-0019](../../02-architecture/decisions/ADR-0019-background-normalized-banding.md) separation statistic. This is the tool Q-003/Q-004 were waiting on *(M)*
- [x] **F010-T7** — Tests: ID-map bookkeeping, aggregation math, band policy, empty-index path, boot-rebuild convergence (`tests/test_faiss_index.py`, `test_ranking.py`, `test_pipeline_integration.py`) *(M)*

## Acceptance criteria

- [ ] AC1: **Bake-off verdict recorded:** winner ≥ 80% leave-one-out top-1 on `field-v1` with the hard-pair table published — or the negative result documented with its roadmap consequence (this AC passes either way *if the evidence is written*; R-004 resolves here).
- [ ] AC2: All M1-registered dogs indexed via backfill; `/healthz` `indexSize` = countable photo docs with active-model embeddings.
- [ ] AC3: A fresh photo of an indexed dog: that dog ranks top-1 (spot-checked across ≥ 5 dogs); an unregistered dog's photo produces visibly lower top scores.
- [ ] AC4: Kill the service → cold boot → identical index (size + spot-check results); rebuild duration logged and ≤ 15 s at current scale.
- [ ] AC5: Photo delete → DELETE `/index` → dog no longer matchable via that photo; re-index of same photoId doesn't duplicate.
- [ ] AC6: Embed+search stage latency ≤ ~1.7 s CPU warm (within the 3 s pipeline budget).

## Definition of Done

Standard DoD + registry rows for **all** evaluated embedders (winners and losers, with numbers) + Q-003 closed + [Embedding & Search](../../03-ai/embedding-and-search.md) updated where reality taught differently.

## Risks & mitigations

**R-004 lives here** — similar Indies may collapse in embedding space: the hard-pair analysis is designed to expose exactly this, cheaply, before M3 builds UX on it; a bad verdict reroutes the roadmap deliberately ([Roadmap sequencing logic](../roadmap.md#sequencing-logic-why-this-order)) · MegaDescriptor licensing/behavior surprises → DINOv2 fallback is a first-class candidate, not an afterthought.

## Expected outcome

A measured, documented answer to "can we tell these dogs apart?" — and if yes, a search layer where every registered dog is findable in milliseconds and every vector is accounted for.
