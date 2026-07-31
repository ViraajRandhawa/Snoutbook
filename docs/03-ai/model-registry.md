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
| `ssdlite-mnv3-v1` | detector | torchvision SSDLite320-MobileNetV3 (COCO) | dog-class recall on field photos; speed. **First real measurement 2026-07-28 — recall disappoints on resting dogs**, see below |
| `fasterrcnn-mnv3-v1` | detector | torchvision FasterRCNN-MobileNetV3-320 | fallback if SSDLite recall disappoints. **It does; measured better on every photo of `web-dogs-v0` for +92 ms.** Adoption is blocked on a re-embed, not on evidence — see below |
| `breed-stanford-v1` | breed | permissive Stanford-Dogs fine-tune (exact HF repo selected during F-009) | Indie-mapping behavior ([Breed Classification](breed-classification.md#the-indie-problem)) |
| `breed-imagenet-dogclasses-v1` | breed | timm ImageNet backbone, dog classes only | zero-dependency fallback |

**License note:** YOLO-family (v5/v8) detectors are excluded despite popularity — AGPL ([Dependencies § license rules](../04-engineering/dependencies.md#license-rules), risk R-005).

### Detector comparison — `web-dogs-v0`, 2026-07-28

Run while live-checking the new breed endpoint; the first time either detector has been measured against real photographs rather than synthetic fixtures. Primary-detection confidence, same 9 photos, same code path:

| photo | `ssdlite-mnv3-v1` | `fasterrcnn-mnv3-v1` |
|---|---|---|
| beagle, standing | 0.994 | 0.999 |
| german shepherd, standing | 0.993 | 0.999 |
| **german shepherd, lying in sun** | **0.059** | **0.996** |
| indie, standing | 0.685 | 0.975 |
| indie, sleeping, small in frame | 0.024 | 0.000 |
| indie (same dog), photo 1 | 0.868 | 0.997 |
| indie (same dog), photo 2 | 0.986 | 0.999 |
| labrador, portrait | 0.889 | 0.999 |
| **labrador, on a couch, partly draped** | **0.327** | **0.998** |
| **pass rate at the 0.5 gate** | **6 / 9** | **7 / 9** |
| **latency (CPU, local)** | 483 ms | 575 ms |

The failures are not near-misses — 0.024 and 0.059 mean the active detector does not see a dog at all, and **the dogs it misses are the ones lying down**, which is the default state of an Indian street dog. Faster R-CNN is higher on every single photo for +19% latency on a request already budgeted in seconds. The one photo both miss is asleep at distance with a bbox of 0.081, under `gate_min_bbox_area` regardless.

### Detector comparison — `web-dogs-v1` (126 photos), 2026-07-31

Nine photos were not enough, and the conclusion above ("higher on every single photo") **did not survive a larger sample**. Re-measured on the set built by `scripts/fetch_eval_dogs.py`: 126 Wikimedia Commons photographs — seven individually-identifiable dogs (3–14 each) plus 40 Indian pariah dogs. Primary-detection confidence through the same code path, counting photos that clear the 0.5 gate:

| slice | `ssdlite-mnv3-v1` | `fasterrcnn-mnv3-v1` | **`cascade-ssdlite-frcnn-v1`** |
|---|---|---|---|
| **all photos** | 74 / 124 (60%) | 99 / 124 (80%) | **103 / 124 (83%)** |
| **black-coated dogs** (Bo, Sunny, Barney) | 11 / 38 | 23 / 38 | **25 / 38** |
| **resting dogs** (lying, sleeping, sitting) | 5 / 10 | 5 / 10 | **6 / 10** |

Two things the nine-photo run got wrong, both recorded rather than smoothed over:

1. **SSDLite is blind to black coats, not merely to resting dogs** ([BUG-029](../07-tracking/bugs.md)). Across 32 photographs of three black dogs it detected **nothing at all** — one of them could not be registered under any threshold.
2. **Faster R-CNN is not strictly better** ([BUG-031](../07-tracking/bugs.md)). On resting dogs the two score **5/10 each — and not the same 5**. Faster R-CNN rescued a dog lying in the Oval Office (0.000 → 0.815) and *lost* a large, sharp, well-lit **Indian Pariah dog asleep on sand: 0.983 → 0.064**. That is the target population in its most characteristic pose, so the straight swap traded one blind spot for another.

**Hence the cascade**, which is the shipping detector as of `2026-07-e`: run SSDLite, and consult Faster R-CNN only when SSDLite returns nothing above `gate_min_dog_confidence`, keeping whichever is more confident. The common path costs exactly what SSDLite always cost; the second pass (~+480 ms) is spent only on photos that were about to become a "No dog found" screen.

**Still unresolved:** 21 of 124 photos clear no detector, including a sleeping Indie **neither** model sees (0.034 / 0.000). Closing that is a model decision — something trained on dogs rather than on COCO — not a threshold one. And all of this is still **web photographs of mostly Western pedigree dogs**; `field-v1` remains the measurement that matters.

### Cross-photo identification — `web-dogs-v1`, 2026-07-31

The detector choice only matters because of what it does to *identification*. Same set, `scripts/crossphoto_eval.py`, same embedder (`dinov2-s-v2`) throughout: enrol 3 photos per dog, then scan every remaining photo — photos the index has never seen — against a gallery of the 7 known dogs plus ~30 Indie distractors.

| | `ssdlite-mnv3-v1` | `fasterrcnn-mnv3-v1` | **`cascade-ssdlite-frcnn-v1`** |
|---|---|---|---|
| dogs enrollable | 6 / 7 (Sunny: none) | 7 / 7 | **7 / 7** |
| held-out photos that reached ranking | 17 | 23 | **26** |
| rejected before ranking | 50 | 42 | **39** |
| **top-1 accuracy** | 16/17 = 94.1% | 22/23 = 95.7% | **25/26 = 96.2%** |
| Bo / Barney (black-coated) | 0 / 0 | 1 / 2 | **2 / 3** |
| confusions | 1 | 1 | 1 |

Two readings, and the second is the one that matters:

- **The embedder is not the problem.** Once a photo clears the gate, identification is 94–96% top-1 against a 31–37 dog gallery, and it barely moves with the detector. The single confusion is the same one every time — Commander → Champ at 0.710, two German Shepherds — which is the honest hard case, not a systemic failure.
- **The gate is the problem, and the detector is the gate's front door.** The headline number changes very little between configurations; what changes is *how many photographs get to be answered at all* — 17 → 26, a 53% increase in usable scans from nothing but a detection change. An accuracy figure quoted without its rejection rate would have made all three configurations look equivalent.

**Caveat that survives all of it:** these are web photographs, mostly of Western pedigree dogs, taken by professionals. `field-v1` — real Indian street dogs, real phones — is still the measurement that decides [R-004](../07-tracking/risks.md) and Q-003.

**Why this has not been adopted despite the evidence** ([BUG-027](../07-tracking/bugs.md)): a detector swap changes bounding boxes → the gate's crop → **every embedding**, which is precisely the mechanism behind BUG-007 and BUG-008. Flipping `ACTIVE_DETECTOR` alone would leave registered dogs embedded under one geometry and scans under another, silently ending all matching. Adoption is a sequenced deploy — swap, bump `pipelineVersion`, rebuild, re-run `scripts/backfill_embeddings.py` over every stored photo, re-verify a self-match on device — and it should ride along with the `field-v1` bake-off rather than be done on 9 Western stock photos.

## Evaluation sets

| Set id | Contents | Status |
|---|---|---|
| `field-v1` | ~20 dogs × 3–5 photos, ≥ 60% Indies, multi-day/multi-angle, self-collected | built during M2 (F-010 task); labeling protocol in [Testing Strategy](../04-engineering/testing-strategy.md#ai-evaluation) |
| `web-dogs-v0` | **9 openly-licensed photographs from Wikimedia Commons** — one real Indian Pariah dog photographed twice, two other Indies (one sleeping), two German Shepherds, two Labradors, one Beagle | ad-hoc, 2026-07-28. Built to live-check the breed endpoint against something other than fixtures, and it immediately earned its keep by surfacing [BUG-027](../07-tracking/bugs.md). **Not an evaluation set in any serious sense** — nine Western stock photos, no ground-truth labelling protocol, and only one dog appearing twice. Good enough to prove a detector is blind to lying dogs; nowhere near good enough to pick a model on |
| `spot-v0` | **1 real registered dog × 3 photos** (the only dog in the live project, pulled from its Storage bucket) + **100 impostor dogs** from Stanford Dogs, of which 60 are beagle-family hard negatives (beagle / basenji / dingo / foxhound / basset) and 40 a spread of other breeds | ad-hoc, 2026-07-26. **Not a substitute for `field-v1` and not treated as one.** Its purpose was narrow and it served it: three photos of one real dog were enough to *prove* the 0.80 threshold was unreachable in practice, and 100 impostors were enough to bound the false-match rate. Its limits are equally clear — one positive dog means no claim about between-dog variation, and web photos of purebreds are not street photos of Indies |

Every registry "Numbers" row must name its set id — numbers without a set are noise.

**Reproducing any of this:** `python scripts/embedder_bakeoff.py --gallery <dir of one folder per dog> --embedders dinov2-s-v1,dinov2-s-v2`. The harness runs the real detector → gate → embedder stages and the real band policy, and reports same-dog vs different-dog distributions, leave-one-out top-1, band outcomes, and the ADR-0019 separation statistic. Point it at `field-v1` when that exists and it produces the M2 bake-off numbers directly.
