# Vision

> **Purpose:** States the problem Snoutbook solves, for whom, and the experience it creates — the document every other document ultimately traces to.
> **Class:** Permanent · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Product Principles](product-principles.md) · [Goals & Metrics](goals-and-metrics.md) · [Scope V1](scope-v1.md)

## The problem

Millions of dogs — in India, tens of millions of community dogs — exist without any persistent identity. People encounter the same dogs every day outside their homes, offices, and chai stalls, yet have no reliable way of knowing:

- the dog's name, or whether it has one
- whether anyone has already registered or cares for it
- its temperament, and whether it is safe to approach
- whether it is sterilized/vaccinated (the ear-notch is easy to miss or misread)
- anything about its breed or background
- whether it has been seen before, by anyone

A dog without identity is "a stray." A dog with a name is a neighbor.

## The vision

**Transform anonymous community dogs into recognizable individuals.**

Instead of seeing *"a random stray dog,"* a person points their phone and experiences:

> **"Meet Bruno."** Friendly. Loves biscuits. Ear-notched (sterilized & vaccinated). Registered by 3 neighbors.

The core experience is a three-beat loop, and everything in Version 1 serves it:

```
See Dog  →  Scan Dog  →  Meet Dog
```

## Who it is for

| User | Situation | What Snoutbook gives them |
|---|---|---|
| **The curious passerby** | Meets a dog on their street or campus | A name and a safe way to interact — familiarity instead of wariness |
| **The community caretaker** | Feeds and watches over local dogs | A way to give "their" dogs durable identities others can discover |
| **The dog lover / new resident** | Wants to know the dogs of a new neighborhood | Discovery: which dogs live here, who they are |

Version 1 targets India first: the density of community dogs, the caretaker culture, and ABC-program context (ear-notching) make it the strongest validation environment. See [Goals & Metrics](goals-and-metrics.md).

## What Snoutbook is not

Not a social network, not a lost-pet service, not an adoption marketplace, not a medical record. Those may earn a place in [Future Ideas](future-ideas.md); Version 1 is **identity, recognition, and discovery only** — enforced by [Scope V1](scope-v1.md).

## Why now

- On-device cameras plus modern visual embeddings make individual-animal re-identification practical without special hardware.
- Firebase-class backends make a two-sided "register / discover" system buildable by one person.
- India's ABC programs have normalized the idea that street dogs are *managed, known* animals — Snoutbook makes that knowledge visible to everyone.

## The bet

If a dog has a name, people treat it differently. Curiosity replaces fear; care replaces avoidance. Version 1 exists to test exactly this: **will people register community dogs, and will recognition work reliably enough in the field to feel like magic?** ([Goals & Metrics](goals-and-metrics.md) defines how we measure the answer.)
