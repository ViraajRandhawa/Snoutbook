# Progress Dashboard

> **Purpose:** The current-state snapshot — where the project stands right now, what blocks it, and the next actions. First thing read every session.
> **Class:** Derived (updated only via session-end protocol; pointers/status only) · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Roadmap](../05-planning/roadmap.md) · [Session Workflow](../00-meta/session-workflow.md)

*Last session: [2026-07-13-004](devlog/2026-07-13-004-env-switch-seam.md)*

## Where we are

| | |
|---|---|
| **Phase** | M0 engineering underway — walking skeleton up on both sides; state management confirmed |
| **Active milestone** | [M0 Foundation](../05-planning/milestones/M0-foundation.md) — Dev OS + F-001 (T1, T3, T5) done; ADR-0016 resolved |
| **Active features** | [F-001 Project scaffolding](../05-planning/features/F-001-project-scaffolding.md) — T1, T3, T5 done; T2 env-switch seam done; **remaining T2 Firebase wiring + T4 need a run-capable environment** (projects now exist); T6 partial |
| **Milestones done** | 0 / 6 |
| **This week's focus** | Remote + Firebase projects done → wire Firebase into the app (finish T2) + T4 Firestore round-trip, on a device/emulator |

## Health

| Signal | State |
|---|---|
| Open S1/S2 bugs | 0 ([bugs](bugs.md)) |
| Toolchain | Flutter 3.44.6, gh, firebase-tools 15.23.0, flutterfire 1.4.0, gcloud, Python 3.11 — installed. `app` (analyze + 7 tests: 3 widget + 4 env) and `ai-service` (ruff/mypy/pytest) gates green. `gh` (ViraajRandhawa) + `firebase` (viraajrandhawa27@gmail.com) **logged in**. Note: `flutter`/`dart` live at `~/scoop/apps/flutter/3.44.6/bin/` and are **off the agent-shell PATH** — invoke by full path |
| Top risks | [R-004](risks.md) Indie separability (resolves at M2 bake-off) · [R-001](risks.md) false-match safety (design controls in place, calibration at M3) |
| Overdue questions | none — Q-001 closed (Riverpod confirmed); Q-007 (M5, release platform) open |
| Budget | $0/mo (nothing deployed) — [Costs](../06-operations/costs.md) |

## Top blockers

- **Finishing F001-T2/T4 needs a run-capable environment.** The projects (`pawid-app-dev`/`-prod`) and remote now exist, so the wiring is unblocked *technically* — but `flutterfire configure` touches native `android/`/`ios/` files and `Firebase.initializeApp` can only be **boot-verified** by running the app (Android emulator on Windows, or Mac/iOS per [ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)). Committing unverified Firebase-init changes is deferred until it can be run. Also needs a call on Android product flavors vs. Dart-only init for the native config files.
- **F001-T4 also needs project setup first:** enable Anonymous Auth + create a Firestore DB (region `asia-south1`) in `pawid-app-dev`.

## Next 3 actions

1. **Finish F001-T2 on a device/emulator** — `flutterfire configure --project=pawid-app-dev --out=lib/firebase_options_dev.dart` (and `pawid-app-prod`); add `firebase_core`; wire `Firebase.initializeApp` off the `envConfigProvider` seam (import the two options files with prefixes to avoid the `DefaultFirebaseOptions` name clash); swap the `FakeAuthRepository` override in `main()` for a real `FirebaseAuthRepository` (add `firebase_auth`). Verify boot on the Android emulator.
2. **F001-T4** — enable Anonymous Auth + Firestore in `pawid-app-dev`, then one authenticated write/read round-trip; confirm the doc in the console (AC3).
3. **F001-T6** — `.env.example` complete; walk [Onboarding](../04-engineering/onboarding.md) §4–6 on this machine; answer **Q-007** (release/market platform). Then tag `v0.0.1`.

## Standing reminders

- **Remote is live:** [`ViraajRandhawa/PawID`](https://github.com/ViraajRandhawa/PawID) (private). `main` is seeded; work lands via PRs (env-switch = PR [#1](https://github.com/ViraajRandhawa/PawID/pull/1)). R-007 (total-loss) cleared. Never push feature work straight to `main`.
- Session start/end protocol: [Session Workflow](../00-meta/session-workflow.md) — the devlog entry is never skipped.
- State management is **Riverpod** ([ADR-0016](../02-architecture/decisions/ADR-0016-riverpod-state-management.md), Accepted): repository providers + `AsyncNotifier`s + `AsyncValue` rendering; override providers with fakes in tests (no Firebase).
- Primary device testing is **iOS via a Mac** ([ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)); Windows runs code + gates + Android-emulator smoke.
