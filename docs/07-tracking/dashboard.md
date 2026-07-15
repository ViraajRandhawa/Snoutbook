# Progress Dashboard

> **Purpose:** The current-state snapshot — where the project stands right now, what blocks it, and the next actions. First thing read every session.
> **Class:** Derived (updated only via session-end protocol; pointers/status only) · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Roadmap](../05-planning/roadmap.md) · [Session Workflow](../00-meta/session-workflow.md)

*Last session: [2026-07-14-001](devlog/2026-07-14-001-beta-vertical-slice.md)*

## Where we are

| | |
|---|---|
| **Phase** | M0 all but complete; a **beta vertical-slice demo** built ahead of the milestone sequence (owner-requested showable build) |
| **Active milestone** | [M0 Foundation](../05-planning/milestones/M0-foundation.md) — Dev OS + F-001 (T1, T3, T4, T5) done; T2 partial (env-switch seam + dev Firebase wired, prod/flavors deferred); ADR-0016 resolved |
| **Active features** | [F-001 Project scaffolding](../05-planning/features/F-001-project-scaffolding.md) — T1/T3/T4/T5 done, T2 partial, T6 partial. **Beta demo** (register + community + mock scan) live on `pawid-app-dev` |
| **Milestones done** | 0 / 6 |
| **This week's focus** | Build the beta on a Mac (iOS); decide how much of the demo code becomes the real M1 registration feature; enable real auth ([TD-BETA-AUTH](tech-debt.md)) |

## Health

| Signal | State |
|---|---|
| Open S1/S2 bugs | 0 ([bugs](bugs.md)) |
| Toolchain | Flutter 3.44.6, gh, firebase-tools 15.23.0, flutterfire 1.4.0, gcloud, Python 3.11 — installed. `app` gates green (`flutter analyze` clean + 7 tests: 3 widget + 4 env); **web build green** (`app/build/web`); `ai-service` (ruff/mypy/pytest) gates green. Firebase deps pinned to 2024 gen ([TD-BETA-DEPS](tech-debt.md)). `gh` (ViraajRandhawa) + `firebase` (viraajrandhawa27@gmail.com) **logged in**. Note: `flutter`/`dart` live at `~/scoop/apps/flutter/3.44.6/bin/` and are **off the agent-shell PATH** — invoke by full path |
| Top risks | [R-004](risks.md) Indie separability (resolves at M2 bake-off) · [R-001](risks.md) false-match safety — note beta scan is a **labelled mock** ([TD-BETA-AI](tech-debt.md)), no real matching yet |
| Overdue questions | none — Q-001 closed (Riverpod confirmed); Q-007 (M5, release platform) open |
| Budget | $0/mo (Firestore free tier; nothing else deployed) — [Costs](../06-operations/costs.md) |

## Top blockers

- **iOS build needs a Mac.** The beta is iOS-ready (Firebase iOS config, camera Info.plist keys, iOS 13 target) but a `.ipa`/device run can only be produced on macOS (ADR-0017). Verified via the web build + a working Android `app-debug.apk` instead.
- **Real auth is console-gated.** Enabling any Firebase Auth provider needs Identity Platform init (a human console click that couldn't be automated); the beta runs on demo auth + open create rule ([TD-BETA-AUTH](tech-debt.md)).

## Next 3 actions

1. **Run the beta on a Mac** (`flutter run --dart-define=ENV=dev`, iOS) — confirm the full flow on a physical iPhone; this is the last M0 exit-criterion needing macOS.
2. **Decide the M1 boundary** — how much of the demo's register/community code (`lib/data/dogs`, `lib/features/register|my_dogs|dog_profile`) is promoted into the real M1 registration feature vs. rewritten (photos → Storage per [TD-BETA-PHOTO](tech-debt.md)).
3. **Make auth real** — enable Anonymous in the console, swap `FakeAuthRepository`→`FirebaseAuthRepository` in `main.dart`, restore the authed create rule ([TD-BETA-AUTH](tech-debt.md)).

## Standing reminders

- **Remote is live:** [`ViraajRandhawa/PawID`](https://github.com/ViraajRandhawa/PawID) (private). `main` is seeded; work lands via PRs (env-switch = PR [#1](https://github.com/ViraajRandhawa/PawID/pull/1)). R-007 (total-loss) cleared. Never push feature work straight to `main`.
- Session start/end protocol: [Session Workflow](../00-meta/session-workflow.md) — the devlog entry is never skipped.
- State management is **Riverpod** ([ADR-0016](../02-architecture/decisions/ADR-0016-riverpod-state-management.md), Accepted): repository providers + `AsyncNotifier`s + `AsyncValue` rendering; override providers with fakes in tests (no Firebase).
- Primary device testing is **iOS via a Mac** ([ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)); Windows runs code + gates + Android-emulator smoke.
