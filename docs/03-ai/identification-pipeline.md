# Identification Pipeline

> **Purpose:** The authoritative stage-by-stage specification of how a photo becomes an identification result — contracts, failure modes, and data written at each stage.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [AI Overview](overview.md) · [API Spec](../02-architecture/api-spec.md) · [Confidence & Matching](confidence-and-matching.md)

Two entry points share these stages: **scan** (`POST /v1/analyze`, stages 1–5) and **registration indexing** (`POST …/index`, stages 1–2 + write-back). The pipeline is synchronous, CPU-only, and must fit the latency budget: ≤ 10 s p50 warm end-to-end for scans, of which pipeline compute ≤ 3 s ([Goals](../01-product/goals-and-metrics.md#identification-quality-the-make-or-break-numbers)).

```
image → [1 detect+gate] → crop → [2 embed] ─→ [3 search] → [4 re-rank+aggregate] → [5 band] → response
                 └──────→ [2b breed estimate]──────────────────────┘ (soft signal + display)
```

## Stage 1 — Detection & quality gate

**In:** decoded JPEG (≤ 4 MB, longest edge ≤ 1280 px per [ADR-0014](../02-architecture/decisions/ADR-0014-client-side-image-compression.md)). **Out:** primary dog crop + quality record, or a typed rejection.

- Detector: COCO-pretrained object detector, class `dog` ([Model Registry](model-registry.md); torchvision SSDLite/MobileNetV3 class — chosen for permissive license and CPU speed, see [Dependencies § license rules](../04-engineering/dependencies.md)).
- **Primary-dog rule:** if multiple dogs detected, take highest `confidence × bbox_area`. One scan identifies one dog ([Known Limitations](../07-tracking/known-limitations.md)).
- **Gate thresholds** (service config, initial values): dog confidence ≥ 0.5 else `NO_DOG_DETECTED`; bbox ≥ 10% of frame else `LOW_QUALITY/too_small`; Laplacian-variance sharpness on the crop below floor ⇒ `LOW_QUALITY/too_blurry`.
- Crop is padded ~10% and resized to the embedder's input.
- **On-device first look (scans, iOS 15+, [ADR-0025](../02-architecture/decisions/ADR-0025-on-device-dog-check.md)):** the app runs Apple Vision with copies of the thresholds above (pinned by `ai-service/tests/test_client_gate_mirror.py`) and answers no-dog / too-small / too-blurry itself, offering "Check it anyway". A found dog is uploaded as a square crop with an optional `clientDetection` box; the service then skips the detector if the box passes its own blur gate and the breed model's dog mass (`client_box_min_dog_mass`), and otherwise runs the detector as usual. `trust_client_detection=false` turns the shortcut off. Indexing never uses a client box.
- **Writes:** `quality` map (dogConfidence, bboxArea, sharpness) — onto the photo doc (registration) or into the response (scan).

## Stage 2 — Embedding

**In:** dog crop. **Out:** L2-normalized float vector (dim per model, target 384).

- One embedder for all dogs; identity = geometry in its space. Candidate models & selection criteria: [Embedding & Search](embedding-and-search.md); final pick is M2's [Q-003](../07-tracking/open-questions.md).
- Deterministic preprocessing (resize, center-pad, normalize) — any change is a new `embeddingModelId` (it changes the geometry).
- **Registration path only:** vector + `embeddingModelId` written to the Firestore photo doc (canonical, [ADR-0007](../02-architecture/decisions/ADR-0007-faiss-firestore-canonical.md)), then added to the live index.

## Stage 2b — Breed estimate (parallel to 3–5)

Top-3 labels + confidences + `indieOrMix` flag from the crop. Label space, Indie mapping, and why this is display-plus-soft-signal only: [Breed Classification](breed-classification.md). On a dog's **first** indexed photo, the estimate is written to the dog doc.

## Stage 3 — Vector search

**In:** query vector. **Out:** top-K photo-level neighbors (K = 20) with cosine scores.

- FAISS `IndexFlatIP` over normalized vectors = exact cosine, full corpus — **no pre-filtering** of any kind ([ADR-0008](../02-architecture/decisions/ADR-0008-soft-candidate-filtering.md)).
- ID map resolves FAISS rows → (photoId, dogId).

## Stage 4 — Re-rank & aggregate

1. **Soft signals** adjust each neighbor's score (breed agreement, geohash proximity) — bounded formula in [Confidence & Matching](confidence-and-matching.md#soft-signal-re-ranking); weights start at 0 and are calibrated at M3.
2. **Per-dog aggregation:** dog score = **max** adjusted score across its photos (a dog's best photo represents it; mean would punish dogs for having varied photos).
3. Output: dogs ranked by score, top-3 kept as candidates.

## Stage 5 — Confidence band

Score, margin, and — once there is a field to compare against — **separation** from the median wrong dog → `high | mid | low` per the [band policy](confidence-and-matching.md#band-policy) ([ADR-0010](../02-architecture/decisions/ADR-0010-confidence-bands.md), extended by [ADR-0019](../02-architecture/decisions/ADR-0019-background-normalized-banding.md)). The service returns band + top-3 candidates **on every band** ([ADR-0020](../02-architecture/decisions/ADR-0020-scan-always-surfaces-closest-dog.md)) — a `low` band hedges the copy, it does not withhold the closest dog. The app renders, records the scan, and never re-derives policy.

## Failure & edge behavior (normative)

| Case | Behavior |
|---|---|
| No dog / low quality | Typed 422s at stage 1 ([API error table](../02-architecture/api-spec.md#error-envelope-all-non-2xx)); nothing downstream runs |
| Empty index (no dogs registered yet) | Skip 3–5, return `band: low` with **empty** candidates — the only genuine no-dog-to-show state ([ADR-0020](../02-architecture/decisions/ADR-0020-scan-always-surfaces-closest-dog.md)); the registration path, not an error |
| Weak best match (`band: low`, index non-empty) | Return the top-3 candidates anyway; the app shows the closest dog as a hedged "N% similar" alongside a register prompt |
| Breed model failure | Log, omit `breed` from response, continue — breed is never load-bearing for identity |
| Photo indexed twice | Idempotent overwrite (same photoId ⇒ same fields, replaced vector) |
| Embedder/model swap | New `embeddingModelId`; index rebuilds only over matching vectors; re-embedding backfill is an operational task ([Embedding & Search § model swaps](embedding-and-search.md#model-swap-procedure)) |

## Observability

Per-request structured log: stage timings, gate results, band, top score & margin, `pipelineVersion` ([Errors & Logging](../04-engineering/errors-and-logging.md)). These logs + scan records are the raw material for M3 threshold calibration.
