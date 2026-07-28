# M4: Knowledge & History

> **Purpose:** Defines milestone M4 — meeting a dog becomes worth something: breed knowledge, safety-first advice, and memory of encounters.
> **Class:** Living · **Status:** Planned
> **Up:** [Roadmap](../roadmap.md) · **Related:** [M3](M3-scan-and-identify.md) · [M5](M5-hardening-and-beta.md) · [Breed Knowledge Base](../../03-ai/breed-knowledge-base.md)

## Goal

M3 delivers the *moment*; M4 makes it *mean something*. The profile grows its knowledge layer (breed info + interaction advice, Indie-first and safety-first), and the app grows its memory (My Dogs, Scan History). This is also the milestone where content quality — the words themselves — is a first-class engineering deliverable with review rules as strict as code.

## Implementation phases

1. **Phase 1 — Content:** author + review the ~30 breed entries; seed pipeline ([F-012](../features/F-012-breed-knowledge.md) content tasks)
2. **Phase 2 — Display:** knowledge blocks on the profile (F-012 UI tasks)
3. **Phase 3 — Memory:** [F-013](../features/F-013-my-dogs-and-history.md) (My Dogs + Scan History lists)

## Features

| ID | Feature | Priority | Status |
|---|---|---|---|
| [F-012](../features/F-012-breed-knowledge.md) | Breed knowledge & interaction advice | P1 | **In progress — started early, 2026-07-28.** Pulled forward from M4 because a scan that identifies a dog and then says nothing useful about it is the weakest part of the loop. 11 of ~30 entries + the profile block shipped; content authoring (T2) and the Firestore seed (T3) remain here |
| [F-013](../features/F-013-my-dogs-and-history.md) | My Dogs & scan history | P2 | Planned |

## Milestone-level work

- [ ] Editorial review pass of all breed content against the [safety rules](../../03-ai/breed-knowledge-base.md#editorial-rules-safety-critical--treat-violations-as-s1-bugs) — every entry, every rule, recorded as done
- [~] Fact-check sources logged in [Reference Material](../../08-reference/reference-material.md#india-domain-knowledge) (≥ 2 per entry per rule 6) — **enforced by test** for every shipped entry (`breed_knowledge_test.dart`), and each entry carries its source URLs into the UI. Logging them centrally in Reference Material is still open
- [x] Classifier display-space ↔ content `breedId` sync verified (no label renders without content; fallback tested) — **automated 2026-07-28** (F012-T6): a test walks every display-space label and asserts it resolves to content with non-empty DOs and DON'Ts, plus an unknown-label case

## Exit criteria

- [ ] A scanned Indie's profile shows: "Looks mostly Indie" → expandable knowledge block with approach/avoid/warning-signs and the standing rabies-safety line — safety content above fun facts, per rules
- [ ] `avoid` temperament tag renders the caution banner over any breed content ([S-08](../../01-product/screens.md#s-08--dog-profile))
- [x] Unknown/unmapped breed labels render the `mixed` fallback — no empty knowledge panel reachable. **Met 2026-07-28**, with one refinement found by the widget test: the heading keeps naming the breed the dog was actually given, so a registrant's "Siberian Husky" is not re-titled "Mixed or unknown" just because the *content* fell back
- [ ] My Dogs and Scan History work per [Flow E](../../01-product/user-flows.md#flow-e--my-dogs--scan-history), including empty states; history rows open matched profiles
- [ ] Seed script idempotency demonstrated (re-run produces zero diffs); content deployed to dev + prod
- [ ] Devlog + dashboard current; tag `v0.4.0`

## Risks specific to this milestone

Content authoring underestimated (~30 entries × research + review is real work — schedule it like code, split across sessions) · advice tone drifting from humble/conservative under "make it engaging" pressure ([Principle 2](../../01-product/product-principles.md#2-safety-before-delight) wins; the seed validator's forbidden-phrase check is the backstop).

## Out of scope for this milestone

Localization (future ideas — schema stays string-only/localizable) · any RAG ([ADR-0011](../../02-architecture/decisions/ADR-0011-curated-breed-knowledge.md)) · community content contributions.
