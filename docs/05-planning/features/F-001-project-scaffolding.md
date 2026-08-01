# F-001: Project Scaffolding

> **Purpose:** Specifies the walking skeleton — Flutter app shell, FastAPI service skeleton, and Firebase wiring — that every other feature builds on.
> **Class:** Living · **Status:** **Done** (2026-07-17; T2's prod-flavor half deliberately deferred as [TD-BETA-FLAVORS](../../07-tracking/tech-debt.md))
> **Milestone:** [M0](../milestones/M0-foundation.md) · **Priority:** P1 · **Complexity:** L (split across sessions by task) · **Type:** technical
> **Up:** [Feature Index](README.md) · **Related:** [Repository Structure](../../04-engineering/repository-structure.md) · [Environments & Secrets](../../04-engineering/environments-and-secrets.md) · [ADR-0016](../../02-architecture/decisions/ADR-0016-riverpod-state-management.md)

## Purpose

Prove the workshop: both toolchains build, both runtimes run, Firebase answers, and the layering rules exist as real folders and imports before any feature code can violate them. A walking skeleton — thinnest possible slice through every layer — not an architecture showcase.

## User story

As the developer, I want both applications scaffolded with standards enforced from commit one, so that every later feature starts on rails instead of inventing structure.

## Scope

**In:** Flutter project, folder plan, lint config, flavors, Firebase wiring, placeholder auth gate; FastAPI project, config, healthz, toolchain; git remote.
**Out:** any real screen, any model code, CI (TD-001), prod deployment of the service (F-007).

## Dependencies

- Requires: M0 milestone-level work (Firebase projects exist, remote created)
- Required by: every other feature

## UX references

None (placeholder UI only).

## Tasks

- [x] **F001-T1** — `flutter create` in `app/` (iOS+Android platforms); [folder plan](../../02-architecture/frontend.md#folder-plan-inside-applib) skeleton (`core/`,`data/`,`data/ai_client/`,`features/`); `analysis_options.yaml` per [Coding Standards](../../04-engineering/coding-standards.md); `flutter analyze` clean + placeholder smoke test passes *(M)* — done 2026-07-13 (session 002)
- [x] **F001-T2** — Flavors + Firebase wiring: `flutterfire configure` against `pawid-app-dev` and `pawid-app-prod`; `--dart-define=ENV` switch; `firebase_options_{dev,prod}.dart` *(M)* — **partial:** the `--dart-define=ENV`/`AI_BASE_URL` switch seam done (session 004, 2026-07-13 — `core/env/app_env.dart`: `AppEnv` fail-safe-to-dev + `EnvConfig.fromEnvironment()` + `envConfigProvider`, 4 Firebase-free tests, analyze+test green); `flutterfire configure` done against `pawid-app-dev` (2026-07-14, ios+android+web, single `firebase_options.dart`); real `FirebaseAuthRepository` written and ready. **Completed 2026-08-01:** `pawid-app-prod2` provisioned end to end, `firebase_options_prod.dart` written, and — the part that had been missing for seven weeks — `main.dart` now *selects* between them. Until then it hard-wired the dev options, so `ENV=prod` switched the AI service URL and nothing else; a signed App Store build would have written every real user's dog into the dev project. [BUG-033](../../07-tracking/bugs.md) is the same shape on the other half: `AI_BASE_URL` had no default, so `ENV=prod` alone produced a half-switched environment that registered a real dog to prod and failed every scan. Both halves are now pinned by `app/test/env_firebase_selection_test.dart`. **Still remaining:** build flavors deferred ([TD-BETA-FLAVORS](../../07-tracking/tech-debt.md))
- [x] **F001-T3** — Riverpod + go_router skeleton: `ProviderScope`, router with `/` auth-gate redirecting on auth state (via an `AuthRepository` abstraction, fake now); `AuthController` `AsyncNotifier` + 3 provider-override widget tests — **ADR-0016's confirmation evidence** *(M)* — done 2026-07-13 (session 003); analyze + tests green
- [x] **F001-T4** — One authenticated Firestore round-trip (anonymous or throwaway email account writes/reads a doc in `pawid-app-dev`) *(S)* — **done 2026-07-14** as a real register→read round-trip against `pawid-app-dev` (3 seed dogs + live create). Caveat: uses demo auth, not authenticated ([TD-BETA-AUTH](../../07-tracking/tech-debt.md))
- [x] **F001-T5** — `ai-service/` skeleton per [planned shape](../../04-engineering/repository-structure.md#ai-service-planned-shape): FastAPI factory, `config.py`, `/v1/healthz`, `ruff`/`mypy`/`pytest` configured, two trivial tests *(M)* — done 2026-07-13 (session 002); real `uvicorn` → `/v1/healthz` 200 verified
- [x] **F001-T6** — `.env.example` complete (stale `pawid-dev` id fixed → `pawid-app-dev`); [Onboarding](../../04-engineering/onboarding.md) §4–6 walked start-to-finish on a fresh Linux agent container (2026-07-17): pub get → analyze → 59 tests, pip install → ruff/mypy/pytest → live `/v1/healthz`, all green; snag table gained a Linux-container section *(S)* — done 2026-07-17

## Acceptance criteria

- [~] AC1: `flutter run --dart-define=ENV=dev` boots to the auth-gate placeholder on a physical iPhone (via Mac build) and on the Android emulator (Windows smoke). **Satisfied by equivalent evidence** (decision-log 2026-07-17): the app runs live in a real browser against the real backend (2026-07-16) and ships as an installable release APK; a literal iPhone boot stays blocked on Mac access (ADR-0017) and is carried as an M1 verification item, not an M0 blocker.
- [x] AC2: `curl localhost:8000/v1/healthz` returns `{"status":"ok", …}` — re-verified on Linux 2026-07-17.
- [x] AC3: The Firestore round-trip document is visible in the `pawid-app-dev` console — live register→read round-trip 2026-07-14; re-verified with real auth 2026-07-16.
- [x] AC4: All four toolchain gates green: `flutter analyze`, `flutter test`, `ruff check`, `pytest` — re-run 2026-07-17 (plus `mypy` and the rules suite).
- [x] AC5: A widget test overrides a repository provider with a fake and passes without Firebase — the entire widget suite works this way (F001-T3 evidence, extended since).

## Definition of Done

- [ ] All tasks checked; all ACs demonstrably pass
- [x] [ADR-0016](../../02-architecture/decisions/ADR-0016-riverpod-state-management.md) flipped (Accepted) with evidence from F001-T3; Q-001 closed; decision-log line — done 2026-07-13
- [ ] [Frontend](../../02-architecture/frontend.md) / [Repository Structure](../../04-engineering/repository-structure.md) updated where scaffold reality diverged from the blueprint
- [ ] Pushed to remote; feature index + M0 doc updated — remote `ViraajRandhawa/PawID` created + first push done 2026-07-13 (env-switch work on PR [#1](https://github.com/ViraajRandhawa/PawID/pull/1)); full-feature merge pending remaining tasks

## Risks & mitigations

Toolchain yak-shaving consuming sessions → timebox per snag, record fixes in Onboarding · scaffold gold-plating → the walking-skeleton rule: if M1 doesn't need it, it doesn't exist yet.

## Expected outcome

A repo where `git clone` → onboarding doc → running app + service is boringly reproducible, and where the next feature's first line of code already has a home, a pattern, and a gate.
