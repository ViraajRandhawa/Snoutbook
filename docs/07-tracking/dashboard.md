# Progress Dashboard

> **Purpose:** The current-state snapshot — where the project stands right now, what blocks it, and the next actions. First thing read every session.
> **Class:** Derived (updated only via session-end protocol; pointers/status only) · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Roadmap](../05-planning/roadmap.md) · [Session Workflow](../00-meta/session-workflow.md)

*Last session: [2026-07-17-001](devlog/2026-07-17-001-m0-closed-m1-code-complete.md)*

## Where we are

| | |
|---|---|
| **Phase** | **M0 done (`v0.0.1`); M1 code-complete.** Real accounts (email/password + Google plumbing + guest), 4-step registration wizard with atomic completion, EXIF-stripping image pipeline, full dog profile with registrant editing, rules v1 emulator-tested (75 checks). Work sits on branch `claude/m0-m1-completion-x62rt1` awaiting review/merge |
| **Active milestone** | [M1 Registration](../05-planning/milestones/M1-registration.md) — every feature's code done; remaining: rules deploy + console providers (owner), device verification (ADR-0017), field work (5+ real dogs, nose attempts, chat usage) |
| **Active features** | [F-002](../05-planning/features/F-002-accounts-and-auth.md) · [F-003](../05-planning/features/F-003-dog-registration.md) · [F-004](../05-planning/features/F-004-photo-capture-upload.md) · [F-005](../05-planning/features/F-005-nose-print-capture.md) · [F-006](../05-planning/features/F-006-dog-profile.md) — all code-complete 2026-07-17 · [F-015](../05-planning/features/F-015-paw-pack-chats.md) — live; only T10 (field) open |
| **Milestones done** | 1 / 6 (`v0.0.1`) |
| **This week's focus** | Deploy rules → enable providers → rebuild APK from this branch → register real dogs with the new wizard (starts `field-v1`); hand the beta over |

## Health

| Signal | State |
|---|---|
| Open S1/S2 bugs | 0 ([bugs](bugs.md)) |
| Toolchain | Gates green on a **fresh Linux container** (2026-07-17): `flutter analyze` clean, **59 tests**, `flutter build web` green; `ruff`/`mypy`/`pytest` green + live `/v1/healthz`; **rules suite 75/75** (`npm run test:rules`, hermetic emulator). Flutter 3.44.6; firebase-tools now a `tools/` devDependency. Owner's Windows box unchanged (`~/scoop/apps/flutter/3.44.6/bin/`) |
| Top risks | **Deployed rules ≠ repo rules** until the owner deploys (new wizard writes would be denied live — top blocker) · [R-004](risks.md) Indie separability (M2 bake-off) · [R-001](risks.md) false-match safety — beta scan is still a labelled mock ([TD-BETA-AI](tech-debt.md)) |
| Overdue questions | none — Q-007 (M5, release platform) open |
| Budget | $0/mo (Firestore free tier). Note: Cloud Storage (TD-BETA-PHOTO) will require enabling billing when provisioned — [Costs](../06-operations/costs.md) |

## Top blockers

- **Rules v1 not deployed.** The repo's `firestore.rules` (photos subcollection, dog updates) is emulator-verified but the live project still runs the old rules — the new wizard/profile-edit writes **fail against the live backend** until `firebase deploy --only firestore:rules` runs (owner credential). Then smoke-check with `node tools/probe_chat_rules.js`.
- **Auth providers off.** Email/Password + Google are coded but disabled in the console; guest sign-in carries the app meanwhile.
- **No device on hand.** Camera permissions, wizard-on-device, and F-002's device ACs need a physical phone (iPhone via Mac per ADR-0017, or Android for the interim APK path).

## Next 3 actions

1. **Owner console pass (~10 min):** deploy rules → live probe → enable Email/Password (Google when OAuth consent is configured).
2. **Rebuild `app-release.apk` from this branch** and register 2–3 real street dogs with the new wizard — one walk covers F-003 AC1, F005-T5's first field notes, and starts `field-v1`.
3. **Review + merge** `claude/m0-m1-completion-x62rt1` → `main` (PR per git workflow), then hand the beta APK + [guide](../06-operations/beta-testing.md) to the tester.

## Standing reminders

- **Remote:** [`ViraajRandhawa/PawID`](https://github.com/ViraajRandhawa/PawID) (private). Work lands via PRs; never push feature work straight to `main`. This session's work: branch `claude/m0-m1-completion-x62rt1`, tag `v0.0.1`.
- Session start/end protocol: [Session Workflow](../00-meta/session-workflow.md) — the devlog entry is never skipped.
- State management is **Riverpod** ([ADR-0016](../02-architecture/decisions/ADR-0016-riverpod-state-management.md), Accepted): repository providers + `AsyncNotifier`s + `AsyncValue` rendering; override providers with fakes in tests (no Firebase).
- Primary device testing is **iOS via a Mac** ([ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)); Windows runs code + gates + Android smoke; Linux containers run the full gate suite incl. the rules emulator.
