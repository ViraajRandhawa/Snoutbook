# Scope — Version 1

> **Purpose:** The authoritative, binding list of what Version 1 includes and excludes; anything not listed as in-scope is out.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Vision](vision.md) · [Future Ideas](future-ideas.md) · [Roadmap](../05-planning/roadmap.md)

## In scope

Every item maps to features in the [Feature Index](../05-planning/features/README.md).

| Capability | Feature(s) |
|---|---|
| Create an account; sign in/out; delete account | F-002, F-014 |
| Register a dog: name, basic details (sex, age band, temperament tags, ear-notch, collar, notes, optional coarse location) | F-003 |
| Capture and store photographs (body/face) | F-004 |
| Capture and store a nose print (stored, not matched — [ADR-0009](../02-architecture/decisions/ADR-0009-nose-print-capture-now.md)) | F-005 |
| View a dog's profile | F-006 |
| Scan a dog and identify it if previously registered | F-008–F-011 |
| Estimate breed and display it (estimate, never assertion) | F-009, F-012 |
| Display breed information and safe-interaction advice (India-first, safety-first) | F-012 |
| Offer registration when a scanned dog is unknown | F-011 → F-003 |
| Minimal lists: My Dogs (registered by me) and Scan History (my scans) | F-013 |
| Comments on dog profiles, with report (comments and dogs), block, delete-own, a word filter and rules agreed before a first comment ([ADR-0021](../02-architecture/decisions/ADR-0021-dog-comments-replace-chat.md); replaced Paw Pack Chats, F-015) | F-016 |

**Platform scope:** Code is developed on Windows; the app is primarily built and device-tested on **iOS via a Mac** ([ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)). Android stays a fully supported target of the single Flutter codebase (secondary in the dev loop). V1 **release/market** sequencing — iOS-first, Android-first (the market is Android-heavy), or both — is open as [Q-007](../07-tracking/open-questions.md). **Language:** English UI.

## Out of scope

These are excluded from V1 regardless of how easy they seem in the moment. Each lives in [Future Ideas](future-ideas.md) with any context worth keeping.

- Social feeds, community posts, direct messages, chat rooms, replies, likes or counts on comments — **out**. Comments on dog profiles are **in** since [ADR-0021](../02-architecture/decisions/ADR-0021-dog-comments-replace-chat.md), bounded by its invariants; breed chat rooms (ADR-0018) were removed
- Browse-all directory of registered dogs — **explicitly out** ([ADR-0018](../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md)); the beta's "Community dogs" screen was drift from the "My Dogs = mine" line above
- Adoption marketplace · lost-pet system · NGO dashboards
- Medical history · vaccination tracking (beyond the ear-notch observation field)
- Push notifications · gamification · reputation systems · donations
- AI-generated stories or content · analytics dashboards
- Nose-print **matching** (capture only in V1)
- Community editing of dog profiles (registrant-only editing in V1)
- Offline scanning · multi-language UI · web app

## Boundary rulings

Recorded here when a scope question is settled, so it never gets re-argued:

| Ruling | Decision | Why |
|---|---|---|
| Optional coarse location on a dog | **In** (capture-only field; soft ranking use in M3+) | Cheap now, materially helps disambiguation among similar Indies ([ADR-0008](../02-architecture/decisions/ADR-0008-soft-candidate-filtering.md)); not a tracking feature |
| Scan history list | **In** (minimal, private, list-only) | Discovery is core ("dogs I've met"); no social surface |
| Ear-notch field | **In** | One boolean with outsized safety/welfare value in India |
| Account deletion | **In** | Google Play policy requires it; also right ([F-014](../05-planning/features/F-014-account-management.md)) |
| Photo EXIF/GPS stripping | **In** | Privacy floor, not a feature ([ADR-0012](../02-architecture/decisions/ADR-0012-public-read-dog-profiles.md)) |
| Breed chat rooms (Paw Pack Chats) | **Out** since 2026-11-13 ([ADR-0021](../02-architecture/decisions/ADR-0021-dog-comments-replace-chat.md)) | Was in by [ADR-0018](../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md) from 2026-07-15. Removed: too much work for too little payoff |
| Comments on dog profiles | **In** ([ADR-0021](../02-architecture/decisions/ADR-0021-dog-comments-replace-chat.md)) | Owner decision 2026-11-13. Bounded by seven invariants (no likes/counts/replies/feed/DMs/profiles/edits); signed-in read only |
| Community dog directory | **Out** ([ADR-0018](../02-architecture/decisions/ADR-0018-paw-pack-chats-in-v1.md)) | Never scoped; removing it restores this document's intent. Note: dog profiles stay public-read per [ADR-0012](../02-architecture/decisions/ADR-0012-public-read-dog-profiles.md) — removal deletes a browse surface, not an access grant |

## Changing this document

Scope changes are always significant: they require an ADR (context, alternatives, consequences), a [Decision Log](../07-tracking/decision-log.md) line, and updates to the roadmap. A new idea, however good, goes to [Future Ideas](future-ideas.md) first — this document only changes when we *decide to build differently*, never as a side effect of enthusiasm.
