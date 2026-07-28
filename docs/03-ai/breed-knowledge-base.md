# Breed Knowledge Base

> **Purpose:** Defines the curated breed-content system — schema, editorial and safety rules, V1 coverage, and the seeding pipeline.
> **Class:** Stable (schema/rules) · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [ADR-0011](../02-architecture/decisions/ADR-0011-curated-breed-knowledge.md) · [Breed Classification](breed-classification.md) · [Data Model](../02-architecture/data-model.md#breedsbreedid)

Human-curated, human-reviewed content; no generation anywhere in the path ([ADR-0011](../02-architecture/decisions/ADR-0011-curated-breed-knowledge.md)). Knowledge retrieval is deliberately boring: the app reads `breeds/{breedId}` from Firestore. **This content never participates in identification.**

## Content schema

**Location, as built (2026-07-28):** one bundled asset, `app/assets/breeds/breed_knowledge.json`, rather than one file per breed under `ai-service/content/breeds/`. Two reasons, both load-bearing: the app is the only consumer today and bundling is what makes safety content work with no network, on a phone standing in front of a dog; and a single file lets the standing safety lines live **once**, in a `universal` block merged into every entry at parse time — which turns editorial rule 3 from something a reviewer checks into something an author cannot omit. The seed script (F012-T3) will read this same file; there must never be a version of the safety content that only one consumer has. The per-breed schema below is otherwise unchanged, plus a `sources` array per entry (title + URL) that the app **renders**, so a reader can check the advice they are being asked to follow.

Schema (repo-versioned, code-reviewed), seeded verbatim into Firestore:

```jsonc
{
  "breedId": "indie",                    // joins from breedEstimate labels
  "name": "Indie (Indian Pariah Dog)",
  "aliases": ["Desi dog", "Indian native dog", "Pariah"],
  "summary": "2–3 sentences, warm and factual",
  "traits": { "size": "medium", "energy": "high", "coat": "short",
              "lifespan": "10–14 years", "heatTolerance": "excellent" },
  "interaction": {
    "approach":   ["Let the dog see you and come to you", "Crouch sideways, avoid looming", "…"],
    "avoid":      ["Direct prolonged eye contact", "Reaching over the head first", "Approaching while it is eating", "…"],
    "warningSigns":["Stiff posture", "Whale eye", "Low growl — back away calmly", "…"]
  },
  "safetyNotes": ["Never touch an unfamiliar dog that is sleeping…",
                  "If bitten or scratched: wash 15 min with soap, seek medical advice about rabies PEP immediately", "…"],
  "indiaContext": "Ear-notch meaning, ABC programs, monsoon/heat behavior, street etiquette",
  "funFacts": ["One of the oldest natural dog lineages…"]
}
```

## Editorial rules (safety-critical — treat violations as S1 bugs)

1. **Safety before charm:** `safetyNotes` and `warningSigns` render before `funFacts`, always ([Screens S-08](../01-product/screens.md#s-08--dog-profile)).
2. **Never certify safety:** no sentence may claim a dog or breed "is safe" / "won't bite." Advice describes *how to reduce risk*, never outcomes ([Principle 2](../01-product/product-principles.md#2-safety-before-delight)).
3. **Rabies awareness is standing content in India:** every entry's `safetyNotes` includes the wash-and-PEP line above verbatim; the Indie entry carries the fuller context. Factual, calm, non-alarmist.
4. **Estimate voice at the seam:** profile copy joins as "Looks mostly {name}" — content must read correctly under that uncertainty (no "your dog").
5. **Breed generalizations stay soft** ("often", "many") — individual temperament tags on the dog outrank breed traits, and the UI orders them that way.
6. **Sources:** each entry's facts are checked against ≥ 2 reputable references (kennel clubs, veterinary sources, Indian animal-welfare orgs — collected in [Reference Material](../08-reference/reference-material.md)); contested claims are dropped, not hedged.

## V1 coverage

**~30 entries, Indie-first** (decision-log 2026-07-13): `indie` (the flagship entry, richest content) · `mixed` (honest fallback: reading any unfamiliar street dog) · then the breeds actually seen on Indian streets and homes: labrador-retriever, german-shepherd, golden-retriever, pomeranian/indian-spitz, rottweiler, doberman, beagle, pug, shih-tzu, dachshund, boxer, great-dane, dalmatian, cocker-spaniel, saint-bernard, husky, rajapalayam, mudhol-hound/caravan, chippiparai, kombai, kanni, himalayan-sheepdog/gaddi, bully-kutta, indian-mastiff, plus common mixes bucket entries. Exact list finalized during F-012 content authoring; classifier display-space mapping ([Breed Classification](breed-classification.md#v1-approach-pretrained-classifier--label-mapping)) must stay in sync — a label with no content entry falls back to `mixed`.

**Fallback rule:** any `breedId` the app can't resolve renders the `mixed` entry — the app never shows an empty knowledge panel.

## Seeding pipeline (F-012 task)

`ai-service/scripts/seed_breeds.py`: validates every JSON against the schema (required fields, rule 3's mandatory line present, no forbidden phrases like "is safe") → writes to `breeds/` via Admin SDK → idempotent (docId = breedId, full overwrite). Run against dev, reviewed in-app, then prod ([Deployment](../06-operations/deployment.md)). Content changes = normal PR-able diffs.

## Future ([AI Roadmap](ai-roadmap.md) / [Future Ideas](../01-product/future-ideas.md))

Hindi + regional translations (schema is localization-ready: string fields only); long-tail breed Q&A is the *only* scenario that reopens the RAG question, per ADR-0011's trigger.
