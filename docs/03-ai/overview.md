# AI System Overview

> **Purpose:** Maps the AI system's components and responsibilities, and draws the hard line between what V1 implements and what stays future work.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Identification Pipeline](identification-pipeline.md) · [Architecture Overview](../02-architecture/overview.md) · [AI Roadmap](ai-roadmap.md)

All AI internals live in this folder; the rest of the system sees only the [API Specification](../02-architecture/api-spec.md). Governing constraints: pretrained models only ([ADR-0006](../02-architecture/decisions/ADR-0006-pretrained-models-only.md)); identity is **purely** a computer-vision problem — text/knowledge systems never participate in matching ([ADR-0011](../02-architecture/decisions/ADR-0011-curated-breed-knowledge.md)).

## The four AI concerns, kept separate

| Concern | Question it answers | V1 mechanism | Doc |
|---|---|---|---|
| **Identity matching** | "Which registered dog is this?" | detector crop → embedding → FAISS exact search → soft re-rank | [Identification Pipeline](identification-pipeline.md), [Embedding & Search](embedding-and-search.md) |
| **Breed classification** | "What does this dog look like?" | pretrained classifier + Indie-aware label mapping | [Breed Classification](breed-classification.md) |
| **Confidence policy** | "What do we tell the user?" | score → band mapping with margin rule | [Confidence & Matching](confidence-and-matching.md) |
| **Knowledge retrieval** | "What should the user know about this kind of dog?" | curated content read from Firestore — no retrieval AI at all in V1 | [Breed Knowledge Base](breed-knowledge-base.md) |

These separations are load-bearing: breed influences identity only as a bounded re-ranking bonus ([ADR-0008](../02-architecture/decisions/ADR-0008-soft-candidate-filtering.md)); knowledge content influences it never.

## Component map (inside `ai-service/`)

```
FastAPI (/v1)                         ← api-spec.md is the contract
 ├─ auth: Firebase ID token verify
 ├─ pipeline/
 │   ├─ detector      "where is the dog?"        → quality gate
 │   ├─ breed         "what does it look like?"  → top-3 + indieOrMix
 │   └─ embedder      "who is it, as a vector?"  → 384-d descriptor
 ├─ search/
 │   ├─ faiss index   in-memory, rebuilt from Firestore at boot (ADR-0007)
 │   └─ ranker        cosine → soft signals → per-dog aggregation → band
 └─ firebase/         Admin SDK: Storage reads, Firestore embedding writes
```

Exact model artifacts and their versions: [Model Registry](model-registry.md). Every stored vector carries its `embeddingModelId`; vectors from different models are never compared.

## V1 / not-V1 — the hard line

**V1 implements:** the pipeline above, CPU-only, exact (brute-force) search, initial thresholds calibrated once at M3, a small field evaluation set, and honest failure UX.

**V1 explicitly does not implement** (all tracked in the [AI Roadmap](ai-roadmap.md) with their trigger conditions):

- nose-print matching ([ADR-0009](../02-architecture/decisions/ADR-0009-nose-print-capture-now.md) — capture only)
- any training or fine-tuning; dataset collection beyond what normal usage stores
- ANN index structures, GPU inference, on-device inference
- RAG/LLM anything
- automated evaluation pipelines (M2's evaluation is a deliberate manual protocol)

## Where AI quality is measured

Identification quality targets (top-1 ≥ 80%, false-high ≤ 2%, etc.) are owned by [Goals & Metrics](../01-product/goals-and-metrics.md). The M2 milestone builds the small field set that measures them; every scan thereafter accumulates labeled data (`uncertain_confirmed` outcomes) that future evaluation and training will stand on ([Data Model → scans](../02-architecture/data-model.md#scansscanid)).
