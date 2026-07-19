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
| Embedder | `dinov2-s-v1` | wired default (F-010 impl landed, 384-d L2-normalized); alt `megadesc-t-v1` loadable but **license-gated off**. Bake-off pending ([Q-003](../07-tracking/open-questions.md)) |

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

## Candidates queued for M2 evaluation

| Prospective modelId | Role | Source to verify | Evaluation gate |
|---|---|---|---|
| `megadesc-t-v1` | embedder | WildlifeDatasets MegaDescriptor-T (HF) | license terms, CPU speed, dog-domain behavior — primary hypothesis |
| `dinov2-s-v1` | embedder | Meta DINOv2 ViT-S/14 | baseline; expected safe fallback |
| `ssdlite-mnv3-v1` | detector | torchvision SSDLite320-MobileNetV3 (COCO) | dog-class recall on field photos; speed |
| `fasterrcnn-mnv3-v1` | detector | torchvision FasterRCNN-MobileNetV3-320 | fallback if SSDLite recall disappoints |
| `breed-stanford-v1` | breed | permissive Stanford-Dogs fine-tune (exact HF repo selected during F-009) | Indie-mapping behavior ([Breed Classification](breed-classification.md#the-indie-problem)) |
| `breed-imagenet-dogclasses-v1` | breed | timm ImageNet backbone, dog classes only | zero-dependency fallback |

**License note:** YOLO-family (v5/v8) detectors are excluded despite popularity — AGPL ([Dependencies § license rules](../04-engineering/dependencies.md#license-rules), risk R-005).

## Evaluation sets

| Set id | Contents | Status |
|---|---|---|
| `field-v1` | ~20 dogs × 3–5 photos, ≥ 60% Indies, multi-day/multi-angle, self-collected | built during M2 (F-010 task); labeling protocol in [Testing Strategy](../04-engineering/testing-strategy.md#ai-evaluation) |

Every registry "Numbers" row must name its set id — numbers without a set are noise.
