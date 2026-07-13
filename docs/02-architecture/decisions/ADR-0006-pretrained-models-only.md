# ADR-0006: PyTorch with pretrained models only — no custom training in V1

> **Purpose:** Records the decision to build the V1 pipeline entirely from off-the-shelf pretrained models, deferring all training and fine-tuning.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [Model Registry](../../03-ai/model-registry.md) · [AI Roadmap](../../03-ai/ai-roadmap.md) · [ADR-0005](ADR-0005-standalone-ai-service.md)

## Decision

V1 uses pretrained weights for all three model roles — detector, breed classifier, embedder ([Model Registry](../../03-ai/model-registry.md)) — run under PyTorch on CPU. No datasets are collected for training, no fine-tuning is performed, before V1 ships.

## Context

Training a re-identification model properly requires labeled per-individual dog datasets we don't have, an evaluation harness we haven't earned, and GPU budget/time that would dwarf the rest of V1. Meanwhile, animal re-ID research has produced strong general-purpose embedders (e.g. MegaDescriptor), and ImageNet-class backbones already separate visual identity surprisingly well.

## Alternatives considered

### Option A — Pretrained everything (chosen)

- **Pros:** Weeks to a working pipeline; zero training infra; forces us to first build the *evaluation* muscle (field test set) that any future training needs anyway; models swap freely behind the service contract.
- **Cons:** Ceiling on accuracy, especially among similar Indies; no control over embedding failure modes; dependent on third-party weights and their licenses ([Dependencies](../../04-engineering/dependencies.md)).

### Option B — Fine-tune an embedder on collected dog data first (rejected for V1)

- **Pros:** Best possible field accuracy; tailored to Indies.
- **Cons:** Chicken-and-egg: the app itself is our best data-collection tool; months of delay before validating whether anyone even *uses* the loop; premature optimization of the layer we can upgrade transparently later.

### Option C — Commercial pet-recognition API (rejected)

- **Pros:** Zero ML work.
- **Cons:** Per-call cost against a $0–15/mo budget; no Indie coverage guarantees; the pipeline is our core competency to develop, not outsource; lock-in at the most strategic layer.

## Trade-offs accepted

V1 accuracy is whatever pretrained embeddings give us — if the M2 field evaluation shows they can't separate similar Indies, that is a *successful, cheap discovery* that reprioritizes the roadmap (risk R-004).

## Reasoning

Validation over perfection ([Principle 7](../../01-product/product-principles.md#7-validation-over-perfection)): the riskiest assumption is product (will people register/scan?), not model SOTA. Pretrained models are the cheapest instrument that can measure both. Meanwhile every scan stores evaluation-grade data (`uncertain_confirmed` = human-labeled matches — [Data Model](../data-model.md#scansscanid)) so the future training path feeds itself.

## Consequences & long-term implications

The [Model Registry](../../03-ai/model-registry.md) tracks exact weights (`embeddingModelId` on every vector prevents cross-model comparisons); an embedder swap requires re-indexing all photos — designed for in [ADR-0007](ADR-0007-faiss-firestore-canonical.md); fine-tuning/datasets/eval-harness work lives in the [AI Roadmap](../../03-ai/ai-roadmap.md) as explicitly post-V1.

## Reversibility

**Easily reversible** — this ADR *is* the deferral; starting training later contradicts nothing. Trigger: field accuracy below [target](../../01-product/goals-and-metrics.md) with users clearly wanting the product.
