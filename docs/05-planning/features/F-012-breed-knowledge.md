# F-012: Breed Knowledge & Interaction Advice

> **Purpose:** Specifies the knowledge layer — authoring the curated breed content, the seed pipeline, and its safety-first display on profiles.
> **Class:** Living · **Status:** Planned
> **Milestone:** [M4](../milestones/M4-knowledge-and-history.md) · **Priority:** P1 · **Complexity:** L (content authoring is real work) · **Type:** product
> **Up:** [Feature Index](README.md) · **Related:** [Breed Knowledge Base](../../03-ai/breed-knowledge-base.md) · [ADR-0011](../../02-architecture/decisions/ADR-0011-curated-breed-knowledge.md) · [S-08](../../01-product/screens.md#s-08--dog-profile)

## Purpose

Make meeting a dog *worth something*: who Indies are, how to read this kind of dog, how to stay safe around it. The words are the deliverable — human-written, fact-checked, safety-ruled content ([editorial rules](../../03-ai/breed-knowledge-base.md#editorial-rules-safety-critical--treat-violations-as-s1-bugs) have S1-bug force). Serves [Principle 2](../../01-product/product-principles.md#2-safety-before-delight) and [Principle 4](../../01-product/product-principles.md#4-indies-are-first-class) directly.

## User story

As someone who just met Bruno, I want to understand what kind of dog he likely is and how to interact safely and kindly, so the meeting becomes a relationship instead of a drive-by.

## Scope

**In:** ~30 content entries per the [coverage list](../../03-ai/breed-knowledge-base.md#v1-coverage) (flagship `indie` + `mixed` fallback first), schema validator + seed script, dev/prod seeding, profile knowledge block (expandable, safety-above-facts ordering), estimate-voice copy seam, fallback rendering, breeds repository + local caching in the app.
**Out:** localization (schema stays localizable), classifier changes (F-009 owns labels; this feature *joins* on them), any generated text ([ADR-0011](../../02-architecture/decisions/ADR-0011-curated-breed-knowledge.md)).

## Dependencies

- Requires: [F-009](F-009-breed-classification.md) (labels), [F-006](F-006-dog-profile.md) (host screen)
- Required by: the pilot's answer to "is meeting a dog valuable?"

## Tasks

- [ ] **F012-T1** — Flagship content: `indie` (richest entry: full `indiaContext` — ear-notch/ABC, monsoon/heat behavior, street etiquette) + `mixed` fallback ("reading any unfamiliar street dog") — written, fact-checked (≥ 2 sources each), reviewed against every editorial rule *(L — content session)*
- [ ] **F012-T2** — Remaining ~28 entries per coverage list; sources logged in [Reference Material](../../08-reference/reference-material.md#india-domain-knowledge) *(L — split across sessions; track count in dashboard)*
- [ ] **F012-T3** — Seed pipeline: `scripts/seed_breeds.py` — schema validation, mandatory-safety-line check, forbidden-phrase check ("is safe", "won't bite"), idempotent write *(M)*
- [ ] **F012-T4** — App: breeds repository (Firestore read + in-memory/local cache; content is static per session) *(S)*
- [ ] **F012-T5** — Profile knowledge block on S-08: "Looks mostly {name}" header → expandable approach/avoid/warning-signs → safety notes → India context → fun facts, in that order; `avoid`-tag banner precedence preserved (F-006's banner outranks content) *(M)*
- [ ] **F012-T6** — Fallback + sync check: unmapped label → `mixed` entry; automated check that every F-009 display-space label resolves to a content entry *(S)*
- [ ] **F012-T7** — Tests: validator units (each rule violation caught); widget test of block ordering; fallback path *(M)*

## Acceptance criteria

- [ ] AC1: A scanned Indie's profile renders the flagship entry with safety content visible before fun facts; the standing rabies line is present verbatim.
- [ ] AC2: Seed script rejects a fixture entry containing "is safe" / missing the safety line; re-running against unchanged content produces zero writes.
- [ ] AC3: Every display-space label renders real content; a synthetic unknown label renders `mixed` — no empty panel reachable (T6's check green).
- [ ] AC4: All shipped entries pass the editorial-review checklist (M4 milestone-level work) — recorded per entry.
- [ ] AC5: Knowledge block reads correctly under estimate uncertainty ("Looks mostly…") for single-label, multi-label, and `indieOrMix` cases.

## Definition of Done

Standard DoD + content review record complete + both environments seeded + feature index/M4 updated.

## Risks & mitigations

Authoring fatigue → flagship-first ordering front-loads the highest-value 20%; entry count is trackable progress · safety-tone drift under engagement pressure → validator's forbidden-phrase list + review checklist are structural backstops.

## Expected outcome

Every profile teaches a little neighborhood dog literacy — Indie-proud, safety-honest — and no user is ever told a dog is "safe."
