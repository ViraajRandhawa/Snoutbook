# F-012: Breed Knowledge & Interaction Advice

> **Purpose:** Specifies the knowledge layer — authoring the curated breed content, the seed pipeline, and its safety-first display on profiles.
> **Class:** Living · **Status:** In progress — **first content set + the profile knowledge block shipped 2026-07-28** (T1, T4, T5, T6, T7); the remaining ~30 entries (T2) and the Firestore seed pipeline (T3) are open. Pulled forward from M4 because a scan that identifies a dog and then says nothing useful about it is the weakest part of the loop, and the content is what makes a meeting worth having
> **Milestone:** [M4](../milestones/M4-knowledge-and-history.md) · **Priority:** P1 · **Complexity:** L (content authoring is real work) · **Type:** product
> **Up:** [Feature Index](README.md) · **Related:** [Breed Knowledge Base](../../03-ai/breed-knowledge-base.md) · [ADR-0011](../../02-architecture/decisions/ADR-0011-curated-breed-knowledge.md) · [S-08](../../01-product/screens.md#s-08--dog-profile)

## Purpose

Make meeting a dog *worth something*: who Indies are, how to read this kind of dog, how to stay safe around it. The words are the deliverable — human-written, fact-checked, safety-ruled content ([editorial rules](../../03-ai/breed-knowledge-base.md#editorial-rules-safety-critical--treat-violations-as-s1-bugs) have S1-bug force). Serves [Principle 2](../../01-product/product-principles.md#2-safety-before-delight) and [Principle 4](../../01-product/product-principles.md#4-indies-are-first-class) directly.

## User story

As someone who just met Bruno, I want to understand what kind of dog he likely is and how to interact safely and kindly, so the meeting becomes a relationship instead of a drive-by.

## Scope

**In:** ~30 content entries per the [coverage list](../../03-ai/breed-knowledge-base.md#v1-coverage) (flagship `indie` + `mixed` fallback first), schema validator + seed script, dev/prod seeding, profile knowledge block (expandable, safety-above-facts ordering), estimate-voice copy seam, fallback rendering, breeds repository + local caching in the app.
**Out:** localization (schema stays localizable), classifier changes (F-009 owns labels; this feature *joins* on them), any generated text ([ADR-0011](../../02-architecture/decisions/ADR-0011-curated-breed-knowledge.md)).

### Where the content comes from (2026-07-28)

The 2026-07-28 request was for the profile to "pull some information from the web" for the DOs and DON'Ts. It does — but at **authoring** time, not at view time, and the distinction is [ADR-0011](../../02-architecture/decisions/ADR-0011-curated-breed-knowledge.md) rather than a preference. Reputable sources were searched and read (WHO on rabies first aid, ASPCA on canine body language, the Government of India's Animal Birth Control Rules 2023, peer-reviewed work on brachycephalic heat risk, Wikipedia on the Pariah landrace), the facts were written down and reviewed against the editorial rules, and **every entry carries its source URLs into the UI**, where the reader can see them.

Fetching or generating this text at view time was not adopted, for three reasons that hold independently: a wrong sentence about approaching an unfamiliar street dog is a *physical safety* defect and nothing reviews a live fetch; the content has to work with no network, on a phone standing in front of a dog; and the corpus for Indian street dogs is thin enough that retrieval would be generating over almost nothing. Reversing this is one new ADR if the pilot ever asks for long-tail breed Q&A — ADR-0011 already names that as the trigger.

**Deviation from the schema doc:** entries live in one bundled asset (`app/assets/breeds/breed_knowledge.json`) rather than one JSON file per breed under `ai-service/content/breeds/`. Two reasons: the app is the only consumer today and bundling is what makes the content work offline, and a single file lets the standing safety lines be written **once** in a `universal` block and merged into every entry, so editorial rule 3 is structurally guaranteed instead of checked per file. T3's seed script will read this same file — there must never be a version of the safety content that only one consumer has.

## Dependencies

- Requires: [F-009](F-009-breed-classification.md) (labels), [F-006](F-006-dog-profile.md) (host screen)
- Required by: the pilot's answer to "is meeting a dog valuable?"

## Tasks

- [x] **F012-T1** — Flagship content: `indie` (richest entry: full `indiaContext` — ear-notch/ABC, monsoon/heat behavior, street etiquette) + `mixed` fallback ("reading any unfamiliar street dog") — written, fact-checked (≥ 2 sources each), reviewed against every editorial rule *(L — content session)*
- [ ] **F012-T2** — Remaining ~28 entries per coverage list; sources logged in [Reference Material](../../08-reference/reference-material.md#india-domain-knowledge). **11 of ~30 written 2026-07-28** (`indie`, `mixed`, labrador-retriever, german-shepherd, pomeranian, golden-retriever, rottweiler, doberman, beagle, pug, shih-tzu, siberian-husky, pit-bull); every other label resolves to `mixed` by the fallback rule, so no panel is ever empty *(L — split across sessions; track count in dashboard)*
- [ ] **F012-T3** — Seed pipeline: `scripts/seed_breeds.py` — schema validation, mandatory-safety-line check, forbidden-phrase check ("is safe", "won't bite"), idempotent write. **Still open**, and now cheaper: the validation rules already exist as executable tests (T7) and the script reads the same canonical file the app bundles *(M)*
- [x] **F012-T4** — App: breeds repository (`data/breeds/breed_knowledge.dart`; parsed once per process behind a `FutureProvider`) *(S)*
- [x] **F012-T5** — Profile knowledge block on S-08: header → **DOs and DON'Ts always visible** → expandable warning signs → safety notes → traits → India context → fun facts → sources; `avoid`-tag banner precedence preserved (F-006's banner outranks content) *(M)*
- [x] **F012-T6** — Fallback + sync check: unmapped label → `mixed` entry; automated check that every F-009 display-space label resolves to content *(S)*
- [x] **F012-T7** — Tests: validator units (forbidden phrases, mandatory rabies line, ≥ 2 sources per entry, label-space coverage); widget tests of block ordering, estimate voice, and the fallback path *(M)*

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
