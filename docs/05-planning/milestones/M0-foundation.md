# M0: Foundation

> **Purpose:** Defines milestone M0 — everything runs, everything is wired, the Dev OS is operating.
> **Class:** Living · **Status:** **Active**
> **Up:** [Roadmap](../roadmap.md) · **Related:** [M1](M1-registration.md) · [Onboarding](../../04-engineering/onboarding.md)

## Goal

Turn the empty repo into a running machine: Flutter app boots on a device, FastAPI service answers locally, Firebase projects exist and are wired, toolchain gates (`analyze`/`ruff`/`pytest`) enforce standards, and the Development OS session loop is actually being followed. M0 proves *the workshop*, not the product.

## Implementation phases

1. **Phase 1 — Dev OS live:** this documentation system committed and operating (done 2026-07-13).
2. **Phase 2 — Scaffolding:** [F-001](../features/F-001-project-scaffolding.md) end to end (started 2026-07-13: T1 Flutter scaffold + T5 ai-service skeleton done; T2 env-switch seam done; remote + Firebase projects now exist — remaining T2 Firebase wiring + T4 round-trip need a run-capable environment).
3. **Phase 3 — Decisions due:** [ADR-0016](../../02-architecture/decisions/ADR-0016-riverpod-state-management.md) (Riverpod, Q-001) confirmed → **Accepted** against the scaffolded app (done 2026-07-13, F001-T3).

## Features

| ID | Feature | Priority | Status |
|---|---|---|---|
| [F-001](../features/F-001-project-scaffolding.md) | Project scaffolding (app shell + service skeleton + Firebase wiring) | P1 | Active — T1 (Flutter scaffold), T3 (Riverpod/ADR-0016), T5 (ai-service skeleton) done; T2 env-switch seam done (Firebase half blocked); T4 blocked on Firebase projects; T6 partial |

## Milestone-level work

- [x] Development OS designed, written, committed (2026-07-13)
- [x] GitHub private remote [`ViraajRandhawa/PawID`](https://github.com/ViraajRandhawa/PawID) created; `main` seeded + feature branch pushed (2026-07-13) — clears [R-007](../../07-tracking/risks.md)
- [x] Firebase projects `pawid-app-dev` + `pawid-app-prod` created (prod left empty), region `asia-south1` set at first resource — 2026-07-13. IDs are `-app-` because bare `pawid-dev`/`pawid-prod` are taken ([decision-log](../../07-tracking/decision-log.md))
- [x] ADR-0016 confirmed (its [confirmation criteria](../../02-architecture/decisions/ADR-0016-riverpod-state-management.md#confirmation-criteria-to-flip-proposed--accepted-at-m0)) → **Accepted**; Q-001 closed — done 2026-07-13 (F001-T3)

## Exit criteria

- [ ] `flutter run` (dev flavor) boots to a placeholder auth gate on a **physical iPhone (via Mac build)** — the primary target ([ADR-0017](../../02-architecture/decisions/ADR-0017-ios-first-testing.md)) — and on the Android emulator (Windows smoke)
- [ ] `uvicorn app.main:app` serves `/v1/healthz` → `ok` locally
- [ ] App (dev flavor) performs one authenticated Firestore round-trip against `pawid-app-dev`
- [ ] `flutter analyze`, `flutter test`, `ruff check`, `pytest` all green
- [x] ADR-0016 resolved (Accepted); decision-log updated — done 2026-07-13 (F001-T3)
- [ ] Devlog + dashboard current; tag `v0.0.1`

## Risks specific to this milestone

Windows/Android toolchain friction eating sessions (mitigation: [Onboarding](../../04-engineering/onboarding.md) snag table, update it as snags appear) · scaffold over-engineering (mitigation: F-001's scope is a walking skeleton, not architecture cosplay).

## Out of scope for this milestone

Any real screen beyond the auth-gate placeholder (M1) · any model code (M2) · CI (TD-001, target M2).
