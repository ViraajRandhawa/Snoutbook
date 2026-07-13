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
| **Active features** | [F-001 Project scaffolding](../05-planning/features/F-001-project-scaffolding.md) — T1, T3, T5 done; T2 env-switch seam done, **Firebase half of T2 + T4 blocked on Firebase**; T6 partial |
| **Milestones done** | 0 / 6 |
| **This week's focus** | Create Firebase projects → finish F-001 (T2 Firebase wiring, T4 Firestore round-trip) |

## Health

| Signal | State |
|---|---|
| Open S1/S2 bugs | 0 ([bugs](bugs.md)) |
| Toolchain | Flutter 3.44.6, gh, firebase-tools 15.23.0, flutterfire 1.4.0, gcloud, Python 3.11 — installed. `app` (analyze + 7 tests: 3 widget + 4 env) and `ai-service` (ruff/mypy/pytest) gates green. **Neither `gh` nor `firebase` is logged in** — both need an interactive owner login |
| Top risks | [R-004](risks.md) Indie separability (resolves at M2 bake-off) · [R-001](risks.md) false-match safety (design controls in place, calibration at M3) |
| Overdue questions | none — Q-001 closed (Riverpod confirmed); Q-007 (M5, release platform) open |
| Budget | $0/mo (nothing deployed) — [Costs](../06-operations/costs.md) |

## Top blockers

- **F-001 can't finish without the Firebase projects, which need an interactive owner login.** Creating `pawid-dev` + `pawid-prod` needs `firebase login` + project creation (owner action). It gates the Firebase half of F001-T2 (`flutterfire configure` + init), F001-T4 (Firestore round-trip), and the F001-T6 onboarding walkthrough. CLIs (`firebase`, `flutterfire`) are installed but **not logged in**. The `--dart-define=ENV`/`AI_BASE_URL` switch seam that plugs into this is already built (session 004).
- **No git remote, and `gh` is not logged in** — R-007 (total-loss) risk stands. Creating the private remote + first push needs an interactive `gh auth login` (owner action).

## Next 3 actions

1. **Owner logins** (both interactive, ~5 min): `firebase login` (→ create `pawid-dev` + `pawid-prod`, region `asia-south1`) and `gh auth login` (→ create private remote + push). These two unblock everything below.
2. **Finish F001-T2** — `flutterfire configure` against dev + prod; wire `Firebase.initializeApp` off the env-selected options (`envConfigProvider` seam already built); swap the `FakeAuthRepository` override in `main()` for the real `FirebaseAuthRepository`.
3. **F001-T4** — one authenticated Firestore round-trip against `pawid-dev`; then F001-T6 (onboarding walkthrough) and answer **Q-007** (release/market platform).

## Standing reminders

- **No git remote yet** — history is local commits only; one disk failure = total loss ([R-007](risks.md)). `gh` is installed — create a private remote + push when ready.
- Session start/end protocol: [Session Workflow](../00-meta/session-workflow.md) — the devlog entry is never skipped.
- State management is **Riverpod** ([ADR-0016](../02-architecture/decisions/ADR-0016-riverpod-state-management.md), Accepted): repository providers + `AsyncNotifier`s + `AsyncValue` rendering; override providers with fakes in tests (no Firebase).
- Primary device testing is **iOS via a Mac** ([ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)); Windows runs code + gates + Android-emulator smoke.
