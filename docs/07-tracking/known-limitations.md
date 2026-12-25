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
| **A dog whose delete fails can be missing from search for up to 6 h** | [ADR-0030](../02-architecture/decisions/ADR-0030-delete-for-good-and-archive.md) takes the dog out of the search index before erasing it, so a deleted dog can never be a scan match; if the erase then fails, the dog is still there but unsearchable. Reordering would need a new ADR (General, 2026-12-11, Duet test pass L35) | The dog itself is erased last, so the owner can retry the delete; berry's full index rebuild (`index_listen_ttl_seconds`, 6 h, [ADR-0032](../02-architecture/decisions/ADR-0032-ai-service-on-berry.md)) brings it back to search meanwhile |

## Product & platform

| Limitation | Why accepted for V1 | Mitigation |
|---|---|---|
| **Online-only** — scanning and registering need connectivity | Pipeline is server-side by design ([ADR-0005](../02-architecture/decisions/ADR-0005-standalone-ai-service.md)) | Designed offline states say so plainly; Firestore cache keeps viewing resilient |
| **First scan after idle is slow (cold start)** | Scale-to-zero is the budget ([ADR-0013](../02-architecture/decisions/ADR-0013-cloud-run-hosting.md)) | "Waking up the dog finder…" UX; min-instances raised during pilot windows |
| **Full photos are stored, not just dog crops** — background bystanders possible | Crop-only storage would discard future training context; guidance reduces occurrence | Frame-the-dog guidance; EXIF/GPS stripped; public-data posture documented ([Security](../02-architecture/security.md#privacy-commitments)); policy work tracked as Q-006 |
| **English-only UI** in a multilingual pilot region | Localization is real work; validation doesn't require it | Copy kept simple; Hindi-first localization is the top future idea if the pilot says so |
| **Registrant-only editing** — community can't fix a wrong temperament tag | Community editing needs moderation machinery ([Future Ideas](../01-product/future-ideas.md#product-ideas)) | We are the pilot's manual moderators (Q-005 owns the policy) |
| **Dog profiles are reported, not reviewed before they appear** | Pilot scale + public-data posture. Since 2026-11-13 any signed-in user can report a dog profile ([ADR-0021](../02-architecture/decisions/ADR-0021-dog-comments-replace-chat.md)); nothing checks a registration before it is public | Maintainer reads `reports/` daily and archives via Admin |
| **Mac required in the dev loop; test-vs-market platform split** | iOS-first testing needs a Mac each build ([ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)); the primary test platform (iOS) differs from the Android-heavy target market | Android-emulator smoke on Windows; single Flutter codebase; release/market sequencing tracked as Q-007 |

## Dog comments

Added by [ADR-0018](../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md) for chat, which [ADR-0021](../02-architecture/decisions/ADR-0021-dog-comments-replace-chat.md) replaced with comments on dog profiles on 2026-11-13. Comments are V1's only user-to-user surface, so its largest privacy and safety exposure: they show **people, in their own words**. These are the shortcomings we accept knowingly. The *debt* rows ([TD-CHAT-MOD](tech-debt.md), [TD-CHAT-THROTTLE](tech-debt.md)) carry over to comments.

| Limitation | Why accepted for V1 | Mitigation |
|---|---|---|
| **The word filter for comments is on the device only** (people's names and a dog's name and notes are also checked by the database) and catches only obvious words; no spam or CSAM scanning | A filtering service is a cost and a false-positive surface a pilot can't justify; moderation is one human reading reports ([TD-CHAT-MOD](tech-debt.md)) | Report + block + delete-own + comment rules; [ADR-0021 revisit triggers](../02-architecture/decisions/ADR-0021-dog-comments-replace-chat.md#reversibility) |
| **No age gating** — nothing verifies a poster is an adult | Age assurance is a compliance project, not a pilot feature | Comment rules; age rating 13+ or higher; hand moderation |
| **Display names are unverified** — impersonation is possible | Names are pseudonyms derived from the uid, not identity claims ([ADR-0012](../02-architecture/decisions/ADR-0012-public-read-dog-profiles.md)) | Names are not tappable and lead nowhere; `authorId` is the real identifier |
| **Block is a client-side mute** | Firestore can't express "not in another user's subcollection", and a server-side block needs Functions ([ADR-0004](../02-architecture/decisions/ADR-0004-firebase-backend.md)) | The blocked person is not told; they are still readable by everyone else, which the block copy says |
| **No server-side rate limit** — a modified client can flood a dog's comments | No Functions in V1; rules can't express rate limits without a forgeable counter ([TD-CHAT-THROTTLE](tech-debt.md)) | 500-char cap in rules; maintainer cleanup at pilot scale |
| **Agreement to the rules is per device** | It is a gate before a first comment, not a legal record | A new device shows the rules again |

