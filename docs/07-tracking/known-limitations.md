# Known Limitations

> **Purpose:** The honest list of what V1 accepts as shortcomings — with the reasoning and the user-facing mitigation for each. These are *not* scheduled for fixing.
> **Class:** Living · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Tech Debt](tech-debt.md) (things we *will* fix) · [Scope V1](../01-product/scope-v1.md) · [Risks](risks.md)

Say the weaknesses before users find them: this list feeds tester onboarding, the store description's honesty check, and support answers. An entry graduates out only by a deliberate decision (usually a roadmap/scope change). If one starts actively hurting the pilot, it becomes a risk-register row too.

## Identification

| Limitation | Why accepted for V1 | Mitigation in the product |
|---|---|---|
| **Puppies outgrow their embeddings** — a dog registered at 3 months may not match at 10 | Appearance genuinely changes; solving needs temporal modeling ([AI Roadmap H2](../03-ai/ai-roadmap.md#horizon-2--research-tracks-unproven-bounded-experiments)) | `ageBand: puppy` visible; re-registration/duplicate-guard merges the identities socially if not technically |
| **Near-identical Indies may be indistinguishable** (littermates, same-street lookalikes) | The margin rule converts this from *wrong answer* to *question* — that's the designed behavior, not a bug | `mid` band asks; coarse location soft signal helps across neighborhoods ([ADR-0008](../02-architecture/decisions/ADR-0008-soft-candidate-filtering.md)) |
| **Wet/muddy/night/occluded photos degrade matching** (monsoon reality included) | Robustness beyond the quality gate is a model problem deferred with training ([ADR-0006](../02-architecture/decisions/ADR-0006-pretrained-models-only.md)) | Quality gate rejects the worst with retake tips; the rest lands in honest `mid`/`low` |
| **One dog per scan** — multi-dog frames identify only the most prominent | Multi-identity UX is disproportionate complexity for V1 | Framing guidance ("one dog, fill the frame"); primary-dog rule is deterministic |
| **Breed estimates are approximate, weakest for Indies** | No classifier has ever been trained on Pariah dogs ([the Indie problem](../03-ai/breed-classification.md#the-indie-problem)) | Estimate voice ("Looks mostly…"), top-3 display, Indie mapping heuristic, never load-bearing for identity |
| **Nose prints are stored, not matched** | Matching is research-stage ([ADR-0009](../02-architecture/decisions/ADR-0009-nose-print-capture-now.md)) | Flow copy is honest ("helps future identification"); archive grows regardless |

## Product & platform

| Limitation | Why accepted for V1 | Mitigation |
|---|---|---|
| **Online-only** — scanning and registering need connectivity | Pipeline is server-side by design ([ADR-0005](../02-architecture/decisions/ADR-0005-standalone-ai-service.md)) | Designed offline states say so plainly; Firestore cache keeps viewing resilient |
| **First scan after idle is slow (cold start)** | Scale-to-zero is the budget ([ADR-0013](../02-architecture/decisions/ADR-0013-cloud-run-hosting.md)) | "Waking up the dog finder…" UX; min-instances raised during pilot windows |
| **Full photos are stored, not just dog crops** — background bystanders possible | Crop-only storage would discard future training context; guidance reduces occurrence | Frame-the-dog guidance; EXIF/GPS stripped; public-data posture documented ([Security](../02-architecture/security.md#privacy-commitments)); policy work tracked as Q-006 |
| **English-only UI** in a multilingual pilot region | Localization is real work; validation doesn't require it | Copy kept simple; Hindi-first localization is the top future idea if the pilot says so |
| **Registrant-only editing** — community can't fix a wrong temperament tag | Community editing needs moderation machinery ([Future Ideas](../01-product/future-ideas.md#product-ideas)) | We are the pilot's manual moderators (Q-005 owns the policy) |
| **No moderation/report button on *dogs*** (registrations, names, photos) | Pilot scale + public-data posture; we sweep manually. **Narrowed 2026-07-15:** chat messages *do* have report + block ([ADR-0018](../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md)) — a UGC surface can't ship without them. Dog content still has none | Testers get a direct feedback channel (release-checklist item) |
| **Mac required in the dev loop; test-vs-market platform split** | iOS-first testing needs a Mac each build ([ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)); the primary test platform (iOS) differs from the Android-heavy target market | Android-emulator smoke on Windows; single Flutter codebase; release/market sequencing tracked as Q-007 |

## Paw Pack Chats

Added by [ADR-0018](../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md). Chat is V1's only user-to-user surface and therefore its largest privacy/safety exposure — a dog directory exposes dogs; a chat room exposes **people, in their own words**. These are the shortcomings we accept knowingly. Distinct from the *debt* rows ([TD-CHAT-MOD](tech-debt.md), [TD-CHAT-RULES](tech-debt.md)) which we intend to repay.

| Limitation | Why accepted for V1 | Mitigation |
|---|---|---|
| **No automated content filtering** (profanity, spam, CSAM) | Filtering is a service, a cost, and a false-positive surface a pilot can't justify; moderation is one human reading reports ([TD-CHAT-MOD](tech-debt.md)) | Report + block + delete-own + house rules (S-14); [ADR-0018 revisit triggers](../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md#reversibility) shrink or close chat if load or incidents arrive |
| **No age gating** — nothing verifies a poster is an adult | Age assurance is a compliance project, not a pilot feature | House rules; small seeded room set; hand moderation |
| **Display names are unverified** — impersonation is possible | Names are pseudonyms derived from the uid, not identity claims ([ADR-0012](../02-architecture/decisions/ADR-0012-public-read-dog-profiles.md): humans stay minimally visible) | Names are not tappable and lead nowhere; `authorId` is the real identifier |
| **Block is a client-side mute** | Firestore can't express "not in another user's subcollection", and a server-side block needs Functions ([ADR-0004](../02-architecture/decisions/ADR-0004-firebase-backend.md)) | Silent to the blocked user; the blocked person is still readable by everyone else — stated in the block copy |
| **No server-side rate limit** — a modified client can flood a room | No Functions in V1; rules can't express rate limits without a forgeable counter ([TD-CHAT-THROTTLE](tech-debt.md)) | Client throttle; 1000-char cap in rules; maintainer cleanup at pilot scale |
| **Message text survives account deletion** (de-attributed) | Hard-deleting bodies tears holes in other people's conversations and destroys report trails | `authorId`/`authorName` stripped → "a neighbour"; delete-own before account deletion; stated plainly in the deletion copy |
| **Rooms may simply sit empty** | Five rooms in a pilot-scale user base may never reach conversational critical mass — the likeliest failure mode ([F-015](../05-planning/features/F-015-paw-pack-chats.md#risks--mitigations)) | Few rooms so activity concentrates; F015-T10 measures honestly; the feature is deleted (and Principle 1 taken back) if it stays dead |
