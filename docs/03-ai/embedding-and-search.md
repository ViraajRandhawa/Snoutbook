# Embedding & Vector Search

> **Purpose:** Specifies the visual-identity embedding (model requirements, candidates, preprocessing) and the FAISS search layer (index, lifecycle, procedures).
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Identification Pipeline](identification-pipeline.md) · [Model Registry](model-registry.md) · [ADR-0007](../02-architecture/decisions/ADR-0007-faiss-firestore-canonical.md)

This layer answers "who is this dog, as geometry": one embedder maps detector crops to L2-normalized vectors; cosine similarity approximates identity. Everything here hides behind the pipeline — swapping any of it never touches the app ([ADR-0005](../02-architecture/decisions/ADR-0005-standalone-ai-service.md)).

## Embedder requirements (V1)

| Requirement | Bar | Why |
|---|---|---|
| Individual discrimination | Separates two similar-looking Indies better than chance by a usable margin (M2 protocol below) | The whole product |
| CPU latency | ≤ 1.5 s per crop on Cloud Run 2 vCPU | 10 s scan budget |
| Size | Fits 4 GiB RAM alongside detector + classifier | [ADR-0013](../02-architecture/decisions/ADR-0013-cloud-run-hosting.md) |
| License | Permissive (no AGPL) | [Dependencies § license rules](../04-engineering/dependencies.md#license-rules) |
| Dimensionality | ≤ 1024 floats (target 384) | Firestore doc economy ([Data Model](../02-architecture/data-model.md#dogsdogidphotosphotoid)) |

## Candidate models (M2 bake-off, resolves [Q-003](../07-tracking/open-questions.md))

1. **MegaDescriptor-T** (WildlifeDatasets) — *primary hypothesis.* Trained specifically for animal individual re-identification across species; exactly our task shape. Verify: license terms, CPU speed, behavior on dogs (its training skews wildlife).
2. **DINOv2 ViT-S/14** (Meta) — *strong general baseline.* Self-supervised features known to separate fine-grained instances; 384-d, fast, permissive. The safe fallback.
3. **Pet re-ID specialist weights** (e.g. DogFaceNet-lineage) — *long shot.* Face-only models likely too brittle for street capture angles; included to be disproven cheaply.

**Bake-off protocol** (M2, detailed in [Testing Strategy § AI evaluation](../04-engineering/testing-strategy.md#ai-evaluation)): self-collected field set — ~20 dogs × 3–5 photos across days/angles, ≥ 60% Indies. Metrics: top-1 identification accuracy (leave-one-photo-out); same-dog vs. different-dog cosine distributions (want visible separation); **hard-pair analysis** on the 5 most similar dog pairs — the make-or-break test for risk R-004. Winner + numbers recorded in the [Model Registry](model-registry.md); loser numbers too (they justify the choice forever).

## Preprocessing contract

Detector crop (+10% pad) → resize to model input → model → **L2-normalize**. Preprocessing is part of the model identity: any change ⇒ new `embeddingModelId`.

## FAISS layer

- `IndexFlatIP` (inner product = cosine on normalized vectors) wrapped in `IndexIDMap`; int IDs map to `(photoId, dogId)` via an in-memory dict rebuilt with the index.
- **Exact, full-corpus search** — at pilot scale (≤ thousands of vectors) brute force is faster than any ANN's overhead *and* has zero recall loss ([ADR-0007](../02-architecture/decisions/ADR-0007-faiss-firestore-canonical.md)).
- K = 20 neighbors fetched; re-ranking and per-dog aggregation happen downstream ([pipeline stage 4](identification-pipeline.md#stage-4--re-rank--aggregate)).

### Lifecycle

```
boot:    collection-group query photos where embeddingModelId == ACTIVE_MODEL
         → matrix → index.add_with_ids()          (seconds at V1 scale; timed in logs)
serve:   /analyze → index.search()
         /index   → Firestore write first (canonical), then index.add()
         /index DELETE → index.remove_ids()
crash/deploy/scale-event: nothing to recover — boot rebuild is the recovery
```

Startup rebuild duration is logged and watched: > 15 s triggers the ADR-0007 revisit (GCS snapshot path).

## Model swap procedure

1. New `embeddingModelId` in the registry; service configured with new ACTIVE_MODEL.
2. Backfill: operational script re-embeds every `body`/`face` photo from Storage, writing new vectors alongside (photo docs hold the active model's vector; prior vectors are overwritten — Firestore holds one embedding per photo by design; the old model's numbers live in the registry, not the database).
3. Bounce service → boot rebuild picks up only ACTIVE_MODEL vectors (mixed-model comparison is structurally impossible).
4. Thresholds **must** be recalibrated — cosine scales are not comparable across models ([Confidence & Matching](confidence-and-matching.md)); decision-log line records the swap.

## Known failure modes (tracked, not hidden)

Same dog wet/muddy vs. dry (monsoon reality), puppy→adult drift, night captures, heavy occlusion — all covered in [Known Limitations](../07-tracking/known-limitations.md) with their UX mitigations; hard-pair Indie similarity is risk R-004 with the M2 bake-off as its resolution gate.
