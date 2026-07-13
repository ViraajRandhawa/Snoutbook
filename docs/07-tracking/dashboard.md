# Progress Dashboard

> **Purpose:** The current-state snapshot — where the project stands right now, what blocks it, and the next actions. First thing read every session.
> **Class:** Derived (updated only via session-end protocol; pointers/status only) · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Roadmap](../05-planning/roadmap.md) · [Session Workflow](../00-meta/session-workflow.md)

*Last session: [2026-07-13-002](devlog/2026-07-13-002-scaffolding-and-ios-pivot.md)*

## Where we are

| | |
|---|---|
| **Phase** | M0 engineering underway — walking skeleton up; toolchains live |
| **Active milestone** | [M0 Foundation](../05-planning/milestones/M0-foundation.md) — Dev OS + F-001 (T1 Flutter scaffold, T5 ai-service skeleton) done |
| **Active features** | [F-001 Project scaffolding](../05-planning/features/F-001-project-scaffolding.md) — T1, T5 done; T3 next; T2/T4 blocked on Firebase |
| **Milestones done** | 0 / 6 |
| **This week's focus** | Finish F-001: Firebase projects → Firebase wiring (T2), Riverpod/ADR-0016 (T3), Firestore round-trip (T4) |

## Health

| Signal | State |
|---|---|
| Open S1/S2 bugs | 0 ([bugs](bugs.md)) |
| Toolchain | Windows: Flutter 3.44.6, gh, firebase-tools 15.23.0, flutterfire 1.4.0, gcloud, Python 3.11 — all installed. `app` gates (analyze/test) and `ai-service` gates (ruff/mypy/pytest) green |
| Top risks | [R-004](risks.md) Indie separability (resolves at M2 bake-off) · [R-001](risks.md) false-match safety (design controls in place, calibration at M3) |
| Overdue questions | none — Q-001 (M0) due during F-001; Q-007 (M5, release platform) newly opened |
| Budget | $0/mo (nothing deployed) — [Costs](../06-operations/costs.md) |

## Top blockers

- **F001-T2 / T4 need the Firebase projects.** Creating `pawid-dev` + `pawid-prod` requires an interactive `firebase login` + project creation (owner action). Until then flavors, Firebase wiring, and the authenticated Firestore round-trip cannot proceed. The CLIs (`firebase`, `flutterfire`) are installed and ready.

## Next 3 actions

1. **Create Firebase projects** `pawid-dev` + `pawid-prod` (region `asia-south1`), then F001-T2 `flutterfire configure` against each (flutterfire + firebase CLIs installed).
2. **F001-T3** — Riverpod `ProviderScope` + `go_router` auth-gate placeholder + one fake `AsyncNotifier` flow + a provider-override widget test → **confirms [ADR-0016](../02-architecture/decisions/ADR-0016-riverpod-state-management.md)** and closes Q-001.
3. **F001-T4** — one authenticated Firestore round-trip against `pawid-dev`; and answer **Q-007** (release/market platform sequencing).

## Standing reminders

- **No git remote yet** — history is a single local commit (session 002 reset per owner request); one disk failure = total loss ([R-007](risks.md)). `gh` is installed — create a private remote + push when ready.
- Session start/end protocol: [Session Workflow](../00-meta/session-workflow.md) — the devlog entry is never skipped.
- Q-001 (Riverpod, [ADR-0016](../02-architecture/decisions/ADR-0016-riverpod-state-management.md)) must be answered during F-001 (F001-T3 is its evidence), not after it.
- Primary device testing is **iOS via a Mac** ([ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)); Windows runs code + gates + Android-emulator smoke.
