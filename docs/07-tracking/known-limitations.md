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
| **No moderation/report button** | Pilot scale + public-data posture; we sweep manually | Testers get a direct feedback channel (release-checklist item) |
| **Mac required in the dev loop; test-vs-market platform split** | iOS-first testing needs a Mac each build ([ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)); the primary test platform (iOS) differs from the Android-heavy target market | Android-emulator smoke on Windows; single Flutter codebase; release/market sequencing tracked as Q-007 |
