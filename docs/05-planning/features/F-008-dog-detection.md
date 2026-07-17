# F-008: Dog Detection & Quality Gate

> **Purpose:** Specifies pipeline stage 1 — finding the dog in the photo and rejecting unusable images with actionable reasons.
> **Class:** Living · **Status:** In progress — detector + gate implemented & verified on real models (2026-07-17); `field-v1` recall/latency evaluation (T5) pending owner photos
> **Milestone:** [M2](../milestones/M2-ai-core.md) · **Priority:** P1 · **Complexity:** M · **Type:** technical
> **Up:** [Feature Index](README.md) · **Related:** [Pipeline stage 1](../../03-ai/identification-pipeline.md#stage-1--detection--quality-gate) · [Model Registry](../../03-ai/model-registry.md) · [API Spec](../../02-architecture/api-spec.md#error-envelope-all-non-2xx)

## Purpose

Everything downstream assumes a clean dog crop; this stage makes that assumption true or fails honestly. It also guards data quality at the source: photos that pass the gate are the corpus every future model trains on. Serves the no-dog-rejection metric (≥ 95%, [Goals](../../01-product/goals-and-metrics.md#identification-quality-the-make-or-break-numbers)).

## User story

As the pipeline, I want a dog located, cropped, and quality-scored — or a typed rejection with a user-fixable reason — so that embeddings and breed estimates only ever see real dogs.

## Scope

**In:** detector integration (torchvision COCO family — `ssdlite-mnv3-v1` first, `fasterrcnn-mnv3-v1` fallback per [registry candidates](../../03-ai/model-registry.md#candidates-queued-for-m2-evaluation)), primary-dog rule, padded crop, gate checks (confidence / bbox-area / sharpness) with config thresholds, `quality` record, wiring into both `/analyze` and `/index` replacing stubs.
**Out:** breed/embedding (F-009/F-010), multi-dog UX (limitation by design), any training.

## Dependencies

- Requires: [F-007](F-007-ai-service-foundation.md)
- Required by: [F-009](F-009-breed-classification.md), [F-010](F-010-embedding-and-search.md)

## Tasks

- [x] **F008-T1** — Detector module: `app/pipeline/detection.py` (`SsdliteDetector`, `FasterRcnnDetector`), COCO dog-class filtered, loaded in the startup path, per-stage latency logged *(M)*
- [x] **F008-T2** — Primary-dog rule + crop: `select_primary` = `confidence × bbox_area` argmax; 10% padded crop clamped to bounds (`app/pipeline/gate.py`) *(S)*
- [x] **F008-T3** — Quality gate: `GATE_*` thresholds from `config.py`; sharpness = crop Laplacian variance normalized to [0,1]; typed `NoDogDetected`/`LowQuality(reason)` → envelope codes *(M)*
- [x] **F008-T4** — Wired into `/analyze` + `/index` (photo-doc `quality` writes on the index path via the admin store) *(S)*
- [ ] **F008-T5** — Registry evaluation: dog-class recall + latency on `field-v1` + a non-dog set → [Model Registry](../../03-ai/model-registry.md). **Blocked on owner `field-v1` photos**; harness ready (`scripts/smoke_pipeline.py`) *(M)*
- [x] **F008-T6** — Tests: gate-math units (each threshold edge + primary rule) in `tests/test_gate.py`; dog/no-dog/blurry/two-dog paths covered *(S)*

## Acceptance criteria

- [ ] AC1: Clear dog photo → detection + crop + `quality` map; two-dog photo → the prominent dog per the rule (fixture-pinned).
- [ ] AC2: Cat photo / empty street → `NO_DOG_DETECTED` (422); tiny distant dog → `LOW_QUALITY/too_small`; motion-blurred → `too_blurry` — each mapping to its distinct retake tip in the app.
- [ ] AC3: Non-dog rejection ≥ 95% on the T5 evaluation set; dog recall ≥ 90% on `field-v1`.
- [ ] AC4: Stage latency within budget share (detector ≤ ~800 ms CPU) — measured and logged.
- [ ] AC5: All gate thresholds tunable via env without redeploy of code (config-only Cloud Run revision).

## Definition of Done

Standard DoD + registry rows (chosen + any rejected detector) with `field-v1` numbers + feature index/M2 updated.

## Risks & mitigations

COCO detectors under-detecting curled-up/partial street dogs → measured in T5, fallback model queued; if both disappoint, threshold-lower + accept-more-noise is the documented trade (decision-log) · sharpness metric misfiring on textured backgrounds → compute on crop only (already specified), tune floor on fixtures.

## Expected outcome

Junk in stops at the door: downstream stages and the training-data future both inherit a corpus where "photo" means "verified dog crop with known quality."
