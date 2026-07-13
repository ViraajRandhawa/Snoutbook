# AI Roadmap

> **Purpose:** Holds everything the AI system deliberately does *not* do in V1 — planned improvements, research tracks, and experiments — each with the trigger that would activate it.
> **Class:** Living · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [AI Overview](overview.md) · [ADR-0006](../02-architecture/decisions/ADR-0006-pretrained-models-only.md) · [Future Ideas](../01-product/future-ideas.md)

Ordering within each horizon ≈ expected value. Nothing here may leak into V1 scope without a scope ADR. Product-level ideas live in [Future Ideas](../01-product/future-ideas.md); this document is models, data, and evaluation only.

## Horizon 1 — Planned next (post-V1, triggers defined)

| Work | What & why | Trigger |
|---|---|---|
| **Threshold recalibration loop** | Re-run the [calibration procedure](confidence-and-matching.md#calibration-procedure-m3-task-repeat-after-any-embedder-change) on accumulated scan ground truth (`uncertain_confirmed` rows) | Every ~500 scans, or any embedder change |
| **Evaluation harness automation** | Script the M2 manual protocol: given a labeled set + modelId, emit the standard metrics table into the registry | Second time anyone runs the manual protocol |
| **Embedder fine-tuning on field data** | Contrastive fine-tune (triplet/ArcFace-style) on our accumulated per-dog photo sets — the direct attack on Indie hard pairs | Field top-1 < 80% target **and** ≥ ~100 dogs with ≥ 3 confirmed photos each |
| **Indie-aware breed classifier** | Fine-tune the classifier with an explicit `indie` class from our own labeled photos; retires the mapping heuristic | ≥ ~1k labeled field photos; Indie recall < 0.8 in the wild |
| **Scan-photo enrollment** | Confirmed scans (`match`/`uncertain_confirmed`) add their photo's embedding to the dog's set — dogs get *more identifiable with every scan* | Careful design first: poisoning risk (wrong confirmation pollutes identity) — needs confidence-gated auto-enroll policy; small ADR |

## Horizon 2 — Research tracks (unproven, bounded experiments)

| Track | Question | First experiment |
|---|---|---|
| **Nose-print matching** ([ADR-0009](../02-architecture/decisions/ADR-0009-nose-print-capture-now.md)) | Can street-condition phone macro shots support ridge-pattern matching? | M2's manual quality review of collected nose images → if promising: segmentation + classical keypoint baseline (SIFT-class) vs. small learned embedder on public nose datasets |
| **Multi-photo query fusion** | Does letting the scanner take 2–3 shots (fused query embedding) beat one shot enough to justify the UX cost? | Offline: simulate with field-set photo pairs |
| **Temporal robustness** | How fast do embeddings drift as puppies grow / coats change seasonally? | Longitudinal slice of field set (same dogs, months apart) — data accrues automatically from pilot scans |
| **On-device pre-gate** | Tiny on-device "is there a dog?" model to kill doomed uploads early | Only if pilot shows meaningful `NO_DOG_DETECTED` rates ([ADR-0005](../02-architecture/decisions/ADR-0005-standalone-ai-service.md) anticipated this) |

## Horizon 3 — Ideas parked (no current intent)

GPU/serverless-GPU hosting (only with fine-tuning workloads); ANN index structures (trigger owned by [ADR-0007](../02-architecture/decisions/ADR-0007-faiss-firestore-canonical.md): > ~100k vectors); cross-region model variants; RAG for long-tail breed Q&A (trigger owned by [ADR-0011](../02-architecture/decisions/ADR-0011-curated-breed-knowledge.md)); federated/on-device embedding.

## Dataset strategy (the quiet foundation)

V1 already collects, as a side effect of normal use: per-dog photo sets (registration), human-verified match labels (`uncertain_confirmed` scans), hard negatives (`uncertain_none`), nose-print archive, and quality-gate statistics. **Consent posture:** stated plainly at registration/scan — imagery may improve recognition models. Every Horizon-1 item is designed to consume exactly this data; no separate collection campaign is planned.

## Experiment hygiene

Every experiment: hypothesis + metric + set id *before* running ([Prompt P-05](../00-meta/prompt-library.md#p-05--ai-experiment)); results — including negative — recorded in the [Model Registry](model-registry.md); anything promoted to the live pipeline goes through the model-swap procedure and recalibration.
