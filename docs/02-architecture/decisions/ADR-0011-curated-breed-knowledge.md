# ADR-0011: Breed knowledge is curated static content in Firestore — no RAG in V1

> **Purpose:** Records the decision to ship breed information and interaction advice as human-curated content seeded into Firestore, deferring any retrieval-augmented generation.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [Breed Knowledge Base](../../03-ai/breed-knowledge-base.md) · [Data Model](../data-model.md#breedsbreedid) · [Scope V1](../../01-product/scope-v1.md)

## Decision

Breed profiles (~30 entries, Indie-first) are authored as structured content in the repo ([Breed Knowledge Base](../../03-ai/breed-knowledge-base.md) owns schema + editorial rules), seeded into the read-only `breeds` collection, and rendered by the app. No LLM, no retrieval system, no generation anywhere in V1.

## Context

The pipeline principle is fixed: RAG, if it ever exists, retrieves *textual breed knowledge only* — identity matching is purely computer vision. So the only question is how breed text gets produced. The content is: small (dozens of breeds, not thousands), slow-changing (breed traits don't update weekly), and **safety-critical** (interaction advice for street dogs, rabies context).

## Alternatives considered

### Option A — Curated static content (chosen)

- **Pros:** Every safety-relevant sentence is human-reviewed before it can reach a user; zero runtime cost/latency/dependencies; works identically offline-cached; content diffs are code-reviewable in the repo; Indie coverage is guaranteed by *us writing it* rather than hoping a corpus contains it.
- **Cons:** Authoring effort (~30 entries, bounded); updates require reseeding (a one-command script); no long-tail breed coverage (fallback entry handles it).

### Option B — RAG over breed references with LLM synthesis (rejected for V1)

- **Pros:** Long-tail coverage; fresh phrasing; less authoring.
- **Cons:** A hallucinated sentence about approaching an unfamiliar street dog is a *physical safety* defect ([Principle 2](../../01-product/product-principles.md#2-safety-before-delight)); adds an LLM dependency, cost, latency, and eval burden to serve ~30 mostly-static pages; the corpus for Indian street dogs barely exists — we'd be generating over thin sources.

### Option C — License commercial breed-database content (rejected)

- **Pros:** Instant breadth, professional copy.
- **Cons:** Cost against a hobby-scale budget; Western purebred orientation — worst coverage exactly where we need it (Indies, community-dog context); licensing friction for a validation pilot.

## Trade-offs accepted

We author and maintain content ourselves; breeds outside the curated set show the honest fallback ("mixed/unknown — here's how to read any street dog") rather than specifics.

## Reasoning

For small, stable, safety-critical content, curation dominates generation on every axis that matters. The interesting AI budget belongs to identification, not prose.

## Consequences & long-term implications

Content lives in the repo (versioned, reviewed) with a seed script (M4 task, F-012); the classifier's label space must map onto curated `breedId`s ([Breed Classification](../../03-ai/breed-classification.md)); if V2 wants long-tail Q&A ("can Indies handle Delhi winters?"), *that* is the RAG trigger — retrieval over vetted sources, generation never touching safety advice, per a new ADR.

## Reversibility

**Easily reversible** — curated entries would seed and ground any future RAG corpus; nothing is wasted.
