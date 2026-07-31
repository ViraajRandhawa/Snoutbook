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

1. ~~**MegaDescriptor-T** (WildlifeDatasets) — *primary hypothesis.*~~ **Ruled out on license, 2026-07-26:** the weights are CC-BY-NC-4.0, and non-commercial terms are ❌ for anything shipped ([Dependencies § license rules](../04-engineering/dependencies.md#license-rules)). It remains loadable for offline evaluation only. This is a genuine loss — it is the one candidate actually trained for the task — and it is why the shipped embedder is a general-purpose backbone.
2. **DINOv2 ViT-S/14** (Meta, Apache-2.0) — *the fallback, now the incumbent* as `dinov2-s-v2`. Self-supervised features that separate fine-grained instances; 768-d after the patch-token concat, ~42 ms/crop on CPU.
3. **Pet re-ID specialist weights** (e.g. DogFaceNet-lineage) — *long shot.* Face-only models likely too brittle for street capture angles; included to be disproven cheaply.

**Bake-off protocol** (M2, detailed in [Testing Strategy § AI evaluation](../04-engineering/testing-strategy.md#ai-evaluation)): self-collected field set — ~20 dogs × 3–5 photos across days/angles, ≥ 60% Indies. Metrics: top-1 identification accuracy (leave-one-photo-out); same-dog vs. different-dog cosine distributions (want visible separation); **hard-pair analysis** on the 5 most similar dog pairs — the make-or-break test for risk R-004. Winner + numbers recorded in the [Model Registry](model-registry.md); loser numbers too (they justify the choice forever).

## Preprocessing contract

Detector box (+10% pad) → **grow to a square using real surrounding pixels** → aspect-preserving letterbox to the model input → model → **L2-normalize**. Preprocessing is part of the model identity: any change ⇒ new `embeddingModelId`.

**The squaring step is load-bearing, and its absence was a real bug** ([BUG-008](../07-tracking/bugs.md), 2026-07-26). Handing a non-square dog box to a backbone's canonical eval transform means `Resize(short side) → CenterCrop(square)`: on a lying dog the crop keeps the torso and throws away the head, on a standing dog it keeps the chest. *Which part of the dog gets embedded then depends on the dog's pose*, so two photos of one animal describe two different pieces of it. Squaring in the gate (`_squared_crop`) uses genuine surrounding image wherever the frame allows, sliding inward at a frame edge rather than clipping; the embedder's letterbox only fills whatever is left over, with the crop's own mean colour.

Blur is still judged on the **tight** box, before squaring, so a textured background can't rescue a smeared dog.

The active embedder additionally builds its descriptor from **`concat(CLS, mean patch tokens)`** — CLS carries "what kind of thing is this", the patch mean carries coat pattern and markings, which is where individual identity actually lives — and averages the result over the crop and its horizontal mirror, so a dog photographed from its left and its right describe the same animal.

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

### Swapping the **detector** is a bigger operation than swapping the embedder

A detector change moves the bounding box → the gate's crop → *the input to every other model*. Two extra obligations follow, and both were learned the hard way ([BUG-029](../07-tracking/bugs.md), [BUG-030](../07-tracking/bugs.md)):

- **Deploy and backfill are one operation, not two.** Between the new revision serving and the re-embed finishing, fresh scans are computed on new crops against vectors from old crops. That does not error — it presents as recognition quietly getting *worse*, which is the same signature as BUG-007/008 and the hardest thing on this project to attribute correctly.
- **Run the backfill with `--refresh-breed`.** `index_photo_bytes` writes a breed estimate only for a dog's *first* indexed photo, which is never the case during a re-embed, so breed estimates silently keep describing the old detector's crop. After a *detector* swap they are not stale but wrong — a Beagle's profile read "Looks mostly Indie", with Indie safety advice, until someone looked at the screen.

Verify with a real scan afterwards and expect the top self-match to be **1.0**. Anything materially below that means the index and the deployed model disagree — i.e. the backfill did not finish — and it is the only cheap signal that catches it.

## Known failure modes (tracked, not hidden)

Same dog wet/muddy vs. dry (monsoon reality), puppy→adult drift, night captures, heavy occlusion — all covered in [Known Limitations](../07-tracking/known-limitations.md) with their UX mitigations; hard-pair Indie similarity is risk R-004 with the M2 bake-off as its resolution gate.
