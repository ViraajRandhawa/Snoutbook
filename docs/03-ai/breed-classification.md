# Breed Classification

> **Purpose:** Specifies how Snoutbook estimates a dog's breed — model approach, label space, the Indie mapping problem, and how estimates are used and displayed.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Identification Pipeline](identification-pipeline.md) · [Breed Knowledge Base](breed-knowledge-base.md) · [ADR-0008](../02-architecture/decisions/ADR-0008-soft-candidate-filtering.md)

Breed is an **estimate with two consumers**: a display fact ("Looks mostly Indie") and a bounded soft re-ranking signal. It is never an identity gate — the design reason is this document's central problem:

## The Indie problem

Every accessible breed classifier is trained on Western purebred datasets (Stanford Dogs' 120 classes, ImageNet's ~120 dog classes, Tsinghua Dogs). **The Indian Pariah dog is not a class in any of them.** A classifier shown an Indie confidently outputs its nearest purebred neighbors — historically `dingo`, `basenji`, `Carolina dog`-alikes, or pale `kelpie`/`podenco`-family guesses. Two consequences shape the whole design:

1. Raw classifier output would mislabel the *majority* of Snoutbook's subjects — unacceptable for display in an Indie-first product ([Principle 4](../01-product/product-principles.md#4-indies-are-first-class)).
2. Any *hard* use of breed for candidate filtering would be least reliable for the most common dogs — why [ADR-0008](../02-architecture/decisions/ADR-0008-soft-candidate-filtering.md) inverted the original breed-filter sketch.

## V1 approach: pretrained classifier + label mapping

Per [ADR-0006](../02-architecture/decisions/ADR-0006-pretrained-models-only.md), no training. Instead:

**Model:** a Stanford-Dogs-class fine-tuned classifier (or ImageNet backbone restricted to its dog classes) from the permissive-license shelf — candidates and the M2 bake-off criteria live in the [Model Registry](model-registry.md); final pick is [Q-004](../07-tracking/open-questions.md).

**Label mapping layer** (ours, in `ai-service/`, versioned as part of `pipelineVersion`):

```
raw class probs (120-way)
  → collapse to display space:  ~30 curated breedIds + "indie" + "mixed"
  → indie heuristic:
      dingo/basenji/carolina-dog-family mass
        ⇒ indieOrMix = true, label "indie" promoted to top
      else flat distribution (top-1 < 0.35) OR top-3 spanning ≥ 3 breed groups
        ⇒ indieOrMix = true, label "mixed" ("Mixed / unsure") promoted to top
  → output: top-3 {label, confidence} + indieOrMix flag
```

The heuristic's constants are service config, tuned during M2 against our own field photos (the bake-off set deliberately over-samples Indies). The mapping table (raw class → breedId) lives beside the service code and is the *only* place raw model labels exist — everything downstream (API, Firestore, app) speaks curated `breedId`s that join to the [Breed Knowledge Base](breed-knowledge-base.md).

## Where breed output flows

| Consumer | What it gets | Rules |
|---|---|---|
| Dog document (`breedEstimate`) | top-3 + `indieOrMix` + `modelId`, written on first indexed photo | Later photos don't overwrite (stability beats churn); manual refresh is a future idea |
| `/v1/analyze` response | same shape, computed on the scan image | Display + soft signal for this scan only |
| Soft re-ranking | breed-agreement bonus between scan estimate and candidate's stored estimate | Bounded; formula in [Confidence & Matching](confidence-and-matching.md#soft-signal-re-ranking) |
| Profile UI | "Looks mostly Indie" phrasing via breeds content | Estimate voice mandatory ([Principle 5](../01-product/product-principles.md#5-honest-machine-humble-claims)); never "Breed: X" |

## Evaluation (M2)

Protocol in [Testing Strategy § AI evaluation](../04-engineering/testing-strategy.md#ai-evaluation): ~100 field photos (≥ 60% Indies), human-labeled into the display space. Metrics: top-1 on display space; **Indie recall** (the number that matters most); non-dog false-accept via the gate. Target is honest usefulness, not benchmarks: Indie recall ≥ 0.8, purebred top-3 ≥ 0.7.

## Future (owned by [AI Roadmap](ai-roadmap.md))

Fine-tuned Indie-aware classifier once field photos accumulate; region-weighted label priors; visual-trait descriptors ("tan, ~15 kg, curled tail") as a classifier-independent description path.
