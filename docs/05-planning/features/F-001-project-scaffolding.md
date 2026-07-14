# F-001: Project Scaffolding

> **Purpose:** Specifies the walking skeleton — Flutter app shell, FastAPI service skeleton, and Firebase wiring — that every other feature builds on.
> **Class:** Living · **Status:** Active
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
- [ ] **F001-T2** — Flavors + Firebase wiring: `flutterfire configure` against `pawid-app-dev` and `pawid-app-prod`; `--dart-define=ENV` switch; `firebase_options_{dev,prod}.dart` *(M)* — **partial (session 004, 2026-07-13):** the `--dart-define=ENV`/`AI_BASE_URL` switch seam done (`core/env/app_env.dart`: `AppEnv` fail-safe-to-dev + `EnvConfig.fromEnvironment()` + `envConfigProvider`, 4 Firebase-free tests, analyze+test green). **Remaining (projects now exist; no longer blocked on them):** run `flutterfire configure` per project → `firebase_options_{dev,prod}.dart`; `Firebase.initializeApp` off the env-selected options; swap the `FakeAuthRepository` override in `main()` for the real `FirebaseAuthRepository`. Needs a **run-capable environment** to verify boot (Android emulator or Mac/iOS per ADR-0017) and a decision on Android product flavors vs. Dart-only init for the native `google-services.json`/`plist`
- [x] **F001-T3** — Riverpod + go_router skeleton: `ProviderScope`, router with `/` auth-gate redirecting on auth state (via an `AuthRepository` abstraction, fake now); `AuthController` `AsyncNotifier` + 3 provider-override widget tests — **ADR-0016's confirmation evidence** *(M)* — done 2026-07-13 (session 003); analyze + tests green
- [ ] **F001-T4** — One authenticated Firestore round-trip (anonymous or throwaway email account writes/reads a doc in `pawid-app-dev`) *(S)* — needs Anonymous Auth + a Firestore DB enabled in the project first
- [x] **F001-T5** — `ai-service/` skeleton per [planned shape](../../04-engineering/repository-structure.md#ai-service-planned-shape): FastAPI factory, `config.py`, `/v1/healthz`, `ruff`/`mypy`/`pytest` configured, two trivial tests *(M)* — done 2026-07-13 (session 002); real `uvicorn` → `/v1/healthz` 200 verified
- [ ] **F001-T6** — `.env.example` complete; [Onboarding](../../04-engineering/onboarding.md) §4–6 walked start-to-finish on this machine; snag table updated with reality *(S)*

## Acceptance criteria

- [ ] AC1: `flutter run --dart-define=ENV=dev` boots to the auth-gate placeholder on a physical iPhone (via Mac build) and on the Android emulator (Windows smoke).
- [ ] AC2: `curl localhost:8000/v1/healthz` returns `{"status":"ok", …}`.
- [ ] AC3: The Firestore round-trip document is visible in the `pawid-app-dev` console.
- [ ] AC4: All four toolchain gates green: `flutter analyze`, `flutter test`, `ruff check`, `pytest`.
- [ ] AC5: A widget test overrides a repository provider with a fake and passes without Firebase.

## Definition of Done

- [ ] All tasks checked; all ACs demonstrably pass
- [x] [ADR-0016](../../02-architecture/decisions/ADR-0016-riverpod-state-management.md) flipped (Accepted) with evidence from F001-T3; Q-001 closed; decision-log line — done 2026-07-13
- [ ] [Frontend](../../02-architecture/frontend.md) / [Repository Structure](../../04-engineering/repository-structure.md) updated where scaffold reality diverged from the blueprint
- [ ] Pushed to remote; feature index + M0 doc updated — remote `ViraajRandhawa/PawID` created + first push done 2026-07-13 (env-switch work on PR [#1](https://github.com/ViraajRandhawa/PawID/pull/1)); full-feature merge pending remaining tasks

## Risks & mitigations

Toolchain yak-shaving consuming sessions → timebox per snag, record fixes in Onboarding · scaffold gold-plating → the walking-skeleton rule: if M1 doesn't need it, it doesn't exist yet.

## Expected outcome

A repo where `git clone` → onboarding doc → running app + service is boringly reproducible, and where the next feature's first line of code already has a home, a pattern, and a gate.
