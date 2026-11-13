# Open Questions

> **Purpose:** Registry of decisions we know we haven't made — each with an owner-milestone and what answering it unblocks.
> **Class:** Living · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Decision Log](decision-log.md) · [Documentation Architecture § placement](../00-meta/documentation-architecture.md#6-placement-table--where-does-x-go)

Add a row the moment "we'll figure that out later" is said out loud — the row *is* the later. Answered questions move to the bottom table with a pointer to where the answer lives (usually an ADR or decision-log line). A question past its needed-by milestone is a blocker and belongs on the [dashboard](dashboard.md).

## Open

| ID | Question | Needed by | What it unblocks / notes |
|---|---|---|---|
| **Q-003** | Which embedder wins the bake-off — `megadesc-t-v1` or `dinov2-s-v1` (or neither at target)? | **M2** (F-010-T2) | The entire matching stack; also resolves risk R-004 by measurement |
| **Q-004** | Which breed classifier source — Stanford-Dogs fine-tune or ImageNet-dog-classes — behaves best under the Indie mapping? | **M2** (F-009-T4) | Breed display + soft signal quality; content label-space sync |
| **Q-005** | Dog deletion/dispute semantics: what happens when someone demands a dog profile's removal (wrong info, contested "ownership", deceased dog)? V1 has archive-only + us as manual moderators — is that enough for the pilot? | **M5** (before strangers use it) | Deletion policy copy, moderation stance; likely a small ADR |
| **Q-006** | Scan-photo retention consent wording: how exactly do we tell users their scan/registration photos may improve recognition models ([AI Roadmap § dataset strategy](../03-ai/ai-roadmap.md#dataset-strategy-the-quiet-foundation))? | **M5** (privacy note + data-safety form) | Honest data-safety declarations; future training legitimacy |
| **Q-008** | Should the breed field be **pre-filled** with the AI's estimate, or **offered** ("we think Indie — use it?")? Today it is pre-filled, captioned as a guess. Pre-filling produces breed data on almost every dog; offering produces data that actually reflects what a person believes, at the cost of a tap and probably many empty fields. This matters beyond display — `breedLabel` is carried at confidence 1.0 into the scan's soft re-rank, so an unexamined pre-fill is a machine guess wearing a human's certainty | **M3** (before `w_breed` is calibrated on real data) | Whether `breedLabel` can be trusted as a distinct signal from `breedEstimate` at all; the answer also decides whether [TD-BREED-WEIGHT](tech-debt.md)'s calibration should treat the two sources separately. Cheap to switch either way — one widget and one caption |
| **Q-007** | Release/market platform sequencing now that dev testing is iOS-first ([ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)): does V1 release iOS-first, Android-first (the India target market is Android-heavy), or both together? | **M5** (store work) | Store accounts (Apple Developer vs. Play), M5 distribution track, [F-014](../05-planning/features/F-014-account-management.md) deletion on both stores, known-limitations framing. **Answered in practice on 2026-08-01 — Android first** (the Mac is gone; Play's account is paid and Apple's is not; India is Android-heavy). Not yet moved to Answered because it was decided *by circumstance* rather than chosen, and [ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md) — which names iOS as the test platform — is now contradicted by the only machine that exists. **That ADR needs superseding, and that is the real open question.** |

## Answered

| ID | Question | Answer |
|---|---|---|
| **Q-002** | Final product name — is "PawID" the release name, or a working title? | **Snoutbook (2026-11-13).** "PawID" was already taken on the App Store. Chosen from names with no App Store match in India/US; the iOS bundle ID became `com.snoutbook.app` (new Firebase iOS apps in both projects). Internal names stay PawID: the repo, Firebase projects, Dart package, Android package `com.pawid.pawid`. A trademark search is still owed before the listings go public. [decision-log](decision-log.md) |
| **Q-001** | Confirm Riverpod as state management | **Yes — confirmed at F001-T3 (2026-07-13).** All three [ADR-0016 confirmation criteria](../02-architecture/decisions/ADR-0016-riverpod-state-management.md#confirmation-criteria-to-flip-proposed--accepted-at-m0) met; ADR-0016 flipped to Accepted; [decision-log](decision-log.md) line recorded |
