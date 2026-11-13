# Product Principles

> **Purpose:** The decision heuristics that settle product arguments before they start; when a choice is unclear, these principles decide.
> **Class:** Permanent · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Vision](vision.md) · [Scope V1](scope-v1.md)

When two options both seem reasonable, the option that better satisfies an earlier principle wins.

## 1. Identity, not social

Snoutbook gives dogs identities; it does not give humans an audience. No feeds, likes, comments, followers, or engagement mechanics — in V1 or in any feature that quietly reintroduces them. A dog's profile is about the dog.

> **Amended 2026-07-15 by [ADR-0018](../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md)** (the non-quiet path this principle demands). Breed-scoped chat rooms (Paw Pack Chats) are in V1: humans get a *place to talk*, still not an *audience*. The amendment is bounded by six invariants — no likes/reactions/counts, no user profiles, no DMs, no feed or ranking, **no comments on dog profiles ever**, and rooms are seeded not user-created. The clause that still binds absolutely: **a dog's profile is about the dog.** Anything beyond those bounds needs its own ADR.

## 2. Safety before delight

A wrong or overconfident answer about a street dog can get someone bitten. Therefore:

- Interaction advice is always conservative; Snoutbook never tells a user a specific dog is "safe."
- Identification uncertainty is shown honestly (the `mid` band asks, never asserts — see [ADR-0010](../02-architecture/decisions/ADR-0010-confidence-bands.md)).
- Rabies awareness is first-class content in India, not fine print. See [Breed Knowledge Base](../03-ai/breed-knowledge-base.md).

## 3. The scan is the product

Every screen exists to serve *See → Scan → Meet*. The scan button is never more than one tap from app open. Any feature that adds friction to scanning must justify itself against this principle.

## 4. Indies are first-class

The Indian Pariah dog and street mixes are the primary subject, not an "unknown breed" fallback. Breed content, classifier label mapping, and profile language treat "Indie" with the same care other apps give purebreds. See [Breed Classification](../03-ai/breed-classification.md).

## 5. Honest machine, humble claims

The AI estimates; it does not pronounce. Breed is an "estimate," a match below certainty is a question ("Is it one of these?"), and failure states offer a graceful next step (register the dog). We would rather miss a match than fabricate one.

## 6. A dog's identity belongs to the neighborhood

Registering a dog does not make a user its owner. Dog profiles are publicly readable; the registrant is minimally exposed ([ADR-0012](../02-architecture/decisions/ADR-0012-public-read-dog-profiles.md)). V1 keeps editing restricted to the registrant for simplicity — community stewardship models live in [Future Ideas](future-ideas.md).

## 7. Validation over perfection

V1 optimizes for learning whether the loop works, not for AI benchmarks. Pretrained models over training pipelines ([ADR-0006](../02-architecture/decisions/ADR-0006-pretrained-models-only.md)), managed services over infrastructure, ten screens over thirty. Ship the "Meet Bruno" moment, measure, then invest.

## 8. Simple enough to maintain alone

One developer must be able to hold the whole system in their head: modular boundaries (app / backend / AI service), boring technology, small reusable components, and documentation that carries the memory ([Dev OS](../00-meta/documentation-architecture.md)). Complexity must buy its way in.

## Applying the principles

- Feature specs cite the principles they serve (see [template](../00-meta/templates/template-feature.md)).
- ADRs cite principles in their Reasoning section.
- A change that violates a principle requires an ADR that explicitly says so and why — silent violations are defects.
