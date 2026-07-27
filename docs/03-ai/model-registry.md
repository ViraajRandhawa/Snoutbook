# Model Registry

> **Purpose:** The living record of every model artifact the pipeline uses or has evaluated — identity, source, license, role, and measured behavior.
> **Class:** Living · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Embedding & Search](embedding-and-search.md) · [Breed Classification](breed-classification.md) · [ADR-0015](../02-architecture/decisions/ADR-0015-versioning-scheme.md)

Rules: every artifact gets a stable `modelId` the moment it's first evaluated; IDs are never reused or redefined; **evaluation numbers are recorded for losers too** (they justify choices permanently). Weights are never committed to git (`.gitignore` blocks them) — they are pulled at container build time and baked into the image ([Deployment](../06-operations/deployment.md)). `pipelineVersion` (date-tag, e.g. `2026-07-a`) bumps whenever any active `modelId`, mapping table, or preprocessing changes.

## Active models

*(no bake-off winner declared yet — the ids below are the **wired defaults** the
pipeline loads when `STUB_PIPELINE=false`, pending the M2 evaluation on `field-v1`.
The "Status" is honest: implementation landed and runs; not yet chosen by numbers.)*

| Role | modelId | Status |
|---|---|---|
| Detector | `ssdlite-mnv3-v1` | wired default (F-008 impl landed 2026-07-17); alt `fasterrcnn-mnv3-v1` also loadable. Bake-off ([Q-004](../07-tracking/open-questions.md) recall check) pending `field-v1` |
| Breed classifier | `breed-imagenet-dogclasses-v1` | wired default (F-009 impl landed); Indie mapping + heuristic live. Evaluation pending ([Q-004](../07-tracking/open-questions.md)) |
| Embedder | `dinov2-s-v2` | **active since 2026-07-26** (768-d L2-normalized). Replaced `dinov2-s-v1`, which was measured mis-cropping the dog — see the artifact records below. Same Apache-2.0 weights, new preprocessing ⇒ new id. Full `field-v1` bake-off still pending ([Q-003](../07-tracking/open-questions.md)) |

**Wired implementation note (2026-07-17):** all candidates sit behind one interface
each (`app/pipeline/{detection,embedding,breed}.py`) and are selected by `ACTIVE_*`
config; the registry factory (`app/pipeline/registry.py`) maps id → class. The breed
mapping table (`app/pipeline/breed_labels.py`, `MAPPING_VERSION=breedmap-2026-07-a`)
is the only place raw model labels exist. Single-image **warm-CPU smoke** on the
pytorch test dog (Windows, not the `field-v1` protocol — indicative only): detector
135 ms, embedder 444 ms, breed 84 ms, search 19 ms → 735 ms total, inside the 3 s
budget. Real per-role latency + accuracy numbers are recorded here after the bake-off
(`scripts/smoke_pipeline.py` is the harness; feed it `field-v1` to produce them).

## Artifact records

Format (one subsection per artifact, kept forever):

```markdown
### <modelId>            e.g. megadesc-t-v1
- **Role:** embedder | detector | breed
- **Source:** <exact weights reference — HF repo + revision hash / torchvision name + version>
- **License:** <license + link — must pass Dependencies § license rules before evaluation>
- **Input / output:** <e.g. 224×224 RGB → 384-d L2-normalized>
- **CPU latency:** <measured ms on Cloud Run 2 vCPU>
- **Evaluated:** <date, evaluation set id>
- **Numbers:** <top-1 / distribution separation / hard-pair result — per Testing Strategy § AI evaluation>
- **Status:** active | evaluated-rejected (why) | retired (replaced by <modelId>)
```

### dinov2-s-v1

- **Role:** embedder
- **Source:** timm `vit_small_patch14_dinov2.lvd142m` (Meta DINOv2 ViT-S/14)
- **License:** Apache-2.0 — passes [Dependencies § license rules](../04-engineering/dependencies.md#license-rules)
- **Input / output:** timm canonical eval transform (resize short side → **centre-crop** 518×518) → 384-d L2-normalized CLS token
- **CPU latency:** 125 ms/crop measured (Apple M-series, 2026-07-26); the 518×518 input is 1369 tokens
- **Evaluated:** 2026-07-26, set `spot-v0` (see Evaluation sets)
- **Numbers:** same-dog pairs **0.622 / 0.635 / 0.712**; different-dog pairs median 0.095, p99 0.653, max 0.797. Leave-one-out top-1 100% (3 queries). Overlap: 1.8% of impostor pairs score above the weakest true pair
- **Status:** retired (replaced by `dinov2-s-v2`) — **not** because the backbone was wrong, but because the preprocessing was. Centre-cropping a non-square dog box discards whichever end of the dog the box is long in, so *which part of the dog got embedded depended on the dog's pose*; the weights themselves are unchanged in v2. Kept loadable for reproducibility

### dinov2-s-v2

- **Role:** embedder — **active**
- **Source:** timm `vit_small_patch14_dinov2.lvd142m`, built at `img_size=224` (identical weights to v1)
- **License:** Apache-2.0
- **Input / output:** gate's square crop → aspect-preserving letterbox to 224×224 → 768-d L2-normalized **concat(CLS, mean patch tokens)**, averaged over the crop and its horizontal mirror
- **CPU latency:** **42 ms/crop** measured (Apple M-series, 2026-07-26) — 3× faster than v1 *including* the second flip pass, because 224² is 257 tokens against v1's 1369
- **Evaluated:** 2026-07-26, set `spot-v0`
- **Numbers:** same-dog pairs **0.662 / 0.705 / 0.764** (v1: 0.622 / 0.635 / 0.712); different-dog pairs median 0.268, p99 0.663, max 0.800. Leave-one-out top-1 100%. Overlap 1.1% of impostor pairs above the weakest true pair (v1: 1.8%) — the discriminative metric, and the one v2 wins on. Live-gallery simulation (one registered dog, a new photo of it): **3/3 `high`**, and 0/87 unregistered dogs falsely asserted
- **Status:** active. **The honest caveat:** the positive sample is *one dog*. These numbers justify shipping v2 over v1 and justify the recalibrated thresholds; they do not answer [Q-003](../07-tracking/open-questions.md), which still needs `field-v1`

### megadesc-t-v1

- **Role:** embedder — **evaluation only, never shipped**
- **Source:** HF `BVRA/MegaDescriptor-T-224` (WildlifeDatasets)
- **License:** **CC-BY-NC-4.0** — non-commercial. [Dependencies § license rules](../04-engineering/dependencies.md#license-rules) is explicit: research-only/non-commercial weights are ❌ for anything shipped, ⚠️ permitted in offline bake-off evaluation only. Verified against the HF model card 2026-07-26, closing the "license unverified" gate that had held this id since F-010
- **Status:** evaluated-rejected (license). Remains in `registry.py` for offline comparison; `ACTIVE_EMBEDDER` must never be set to it on a deployed service. This is a real cost, not a formality — it is the one model in the registry actually *trained* for animal individual re-ID, and the licence is why the shipped path is a general-purpose backbone instead

## Candidates queued for M2 evaluation

| Prospective modelId | Role | Source to verify | Evaluation gate |
|---|---|---|---|
| ~~`megadesc-t-v1`~~ | embedder | WildlifeDatasets MegaDescriptor-T (HF) | **closed 2026-07-26: CC-BY-NC-4.0 fails the license gate.** Evaluation-only from here |
| ~~`dinov2-s-v1`~~ | embedder | Meta DINOv2 ViT-S/14 | evaluated 2026-07-26, retired in favour of `dinov2-s-v2` |
| `dinov2-b-v2` | embedder | Meta DINOv2 ViT-B/14 with registers, v2 preprocessing | the upgrade path if ViT-S stops separating dogs as the gallery grows. 1536-d exceeds the 1024-float Data Model target, so adopting it is a schema decision, not a config flip |
| `ssdlite-mnv3-v1` | detector | torchvision SSDLite320-MobileNetV3 (COCO) | dog-class recall on field photos; speed |
| `fasterrcnn-mnv3-v1` | detector | torchvision FasterRCNN-MobileNetV3-320 | fallback if SSDLite recall disappoints |
| `breed-stanford-v1` | breed | permissive Stanford-Dogs fine-tune (exact HF repo selected during F-009) | Indie-mapping behavior ([Breed Classification](breed-classification.md#the-indie-problem)) |
| `breed-imagenet-dogclasses-v1` | breed | timm ImageNet backbone, dog classes only | zero-dependency fallback |

**License note:** YOLO-family (v5/v8) detectors are excluded despite popularity — AGPL ([Dependencies § license rules](../04-engineering/dependencies.md#license-rules), risk R-005).

## Evaluation sets

| Set id | Contents | Status |
|---|---|---|
| `field-v1` | ~20 dogs × 3–5 photos, ≥ 60% Indies, multi-day/multi-angle, self-collected | built during M2 (F-010 task); labeling protocol in [Testing Strategy](../04-engineering/testing-strategy.md#ai-evaluation) |
| `spot-v0` | **1 real registered dog × 3 photos** (the only dog in the live project, pulled from its Storage bucket) + **100 impostor dogs** from Stanford Dogs, of which 60 are beagle-family hard negatives (beagle / basenji / dingo / foxhound / basset) and 40 a spread of other breeds | ad-hoc, 2026-07-26. **Not a substitute for `field-v1` and not treated as one.** Its purpose was narrow and it served it: three photos of one real dog were enough to *prove* the 0.80 threshold was unreachable in practice, and 100 impostors were enough to bound the false-match rate. Its limits are equally clear — one positive dog means no claim about between-dog variation, and web photos of purebreds are not street photos of Indies |

Every registry "Numbers" row must name its set id — numbers without a set are noise.

**Reproducing any of this:** `python scripts/embedder_bakeoff.py --gallery <dir of one folder per dog> --embedders dinov2-s-v1,dinov2-s-v2`. The harness runs the real detector → gate → embedder stages and the real band policy, and reports same-dog vs different-dog distributions, leave-one-out top-1, band outcomes, and the ADR-0019 separation statistic. Point it at `field-v1` when that exists and it produces the M2 bake-off numbers directly.
