# Devlog 2026-07-13-004: F001-T2 env switch seam + remote wired + Firebase projects created

> **Purpose:** Records development session 004 of 2026-07-13.
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [F-001](../../05-planning/features/F-001-project-scaffolding.md) · [Environments & Secrets](../../04-engineering/environments-and-secrets.md) · [M0](../../05-planning/milestones/M0-foundation.md)

| Field | Value |
|---|---|
| **Date** | 2026-07-13 (work spanned into 2026-07-14) |
| **Session objective** | Build the Firebase-free half of F001-T2 (the `--dart-define=ENV` switch) while the owner logins were blocking — then, once the owner authenticated mid-session, wire the remote and create the Firebase projects |
| **Time spent** | ~1 AI-assisted session |
| **Overall project progress** | M0 in progress — F-001 at 3/6 tasks done + T2 env-switch seam; **remote + both Firebase projects now exist** (2 M0 milestone items done); 0 / 6 milestones complete |
| **Confidence level** | High — env seam is green against real gates; remote + projects verified live. The remaining T2 Firebase *wiring* is deliberately deferred to a run-capable environment (can't boot-verify from here) |

## Tasks completed

- **F001-T2 (partial — non-Firebase half):** `app/lib/core/env/app_env.dart` — `AppEnv{dev,prod}` with `AppEnv.fromName` that **fails safe to `dev`** on unknown/empty ENV (never prod); `EnvConfig.fromEnvironment()` reading `--dart-define=ENV`/`AI_BASE_URL`; `envConfigProvider`. 4 Firebase-free tests. `flutter analyze` clean; **all 7 app tests pass**. Committed + PR'd.
- **M0 milestone-level work — remote:** created/used the private remote `ViraajRandhawa/PawID`, seeded `main` (first push), pushed the session's work as `feat/F-001-env-switch`, opened draft PR [#1](https://github.com/ViraajRandhawa/PawID/pull/1). **R-007 total-loss gap closed.**
- **M0 milestone-level work — Firebase:** created `pawid-app-dev` + `pawid-app-prod` (display names "PawID Dev"/"PawID Prod"). Bare `pawid-dev`/`pawid-prod` are taken globally → chose `-app-` IDs (owner-selected).
- **Reality capture:** propagated the finalized project IDs across all canonical/operational docs; ticked the two now-done M0 items; refreshed dashboard blockers + next actions.

## Features progressed

- **F-001 Project scaffolding:** T2's env/flavor switch seam done (Firebase wiring remains); the two external prerequisites it named (remote + projects) are now satisfied, so T2/T4 move from *blocked-on-Firebase* to *needs-a-run-capable-environment*. T1/T3/T5 done; T6 partial.

## Architecture changes

- **Project IDs finalized** as `pawid-app-dev` / `pawid-app-prod` (decision-log + [environments-and-secrets.md](../../04-engineering/environments-and-secrets.md) + overview/backend/deployment/onboarding updated). Historical devlogs 001–003 keep the original `pawid-dev`/`pawid-prod` (append-only; accurate as of then).
- New folder `app/lib/core/env/` (cross-cutting config under `core/`). The frontend.md folder-plan reconciliation (F-001 DoD item) is **deferred to T2 completion**, when the Firebase-options selection also lands there.

## Files modified

- **New app code:** `app/lib/core/env/app_env.dart`; `app/test/core/env/app_env_test.dart`. No new dependency (seam uses only `dart:core` + `flutter_riverpod`).
- **Docs:** F-001 (T2 partial + T4/AC3 IDs + DoD remote note); decision-log (project-IDs line + env-switch line); dashboard (rewritten blockers/next-actions/toolchain); M0 (2 items ticked, IDs, phase note); risks (R-007 remote live); environments-and-secrets / overview / backend / deployment / onboarding (ID rename); devlog index; this devlog.
- **Cloud/remote (not in the diff):** private GitHub remote + `main` + `feat/F-001-env-switch` + PR #1; Firebase projects `pawid-app-dev`/`pawid-app-prod`.

## Problems encountered → solutions

- **`flutter`/`dart`/`flutterfire` not on the agent-shell PATH.** → Located the scoop installs (`~/scoop/apps/flutter/3.44.6/bin/flutter.bat`, `~/AppData/Local/Pub/Cache/bin/flutterfire.bat`) and invoked by full path. Recorded in agent memory + the dashboard toolchain note; belongs in the onboarding snag table at F001-T6.
- **`firebase projects:create pawid-dev` failed — ID taken globally.** → Owner chose the `pawid-app-*` scheme; both created cleanly; docs updated to match.
- **`firebase login` typed into the embedded shell errored (non-interactive).** → The owner authenticated in their own terminal; per-user credentials on disk were then visible to the agent shell (`gh auth status`, `firebase login:list` both confirmed logged in).

## Architectural decisions

- Decision-log: project IDs `pawid-app-dev`/`-prod` (bare IDs taken; IDs immutable). Env switch fails safe to `dev` (never `prod`); `AI_BASE_URL` per-device, no default; env config in `app/lib/core/env/`. Neither ADR-worthy.

## Lessons learned

- When the planned next actions are auth-gated, there is still honest in-scope progress in the *seam* the blocked work plugs into — and the owner may clear the gate mid-session, so leave the seam ready to receive the real wiring.
- Stopped short of `flutterfire configure` on purpose: it edits native `android/`/`ios/` files and `Firebase.initializeApp` is only truly verified by running the app. `flutter analyze` passing is **not** boot-verification. Committing unrunnable Firebase-init changes would violate verify discipline — better as a focused step where the app can actually launch.

## Technical debt

- **Created:** none. Deferred (not debt): frontend.md folder-plan mention of `core/env/`; onboarding snag-table entry for the off-PATH toolchain (both land at their natural task).
- **Resolved:** R-007 total-loss/backup gap (off-machine remote now exists).

## Current blockers

- **Remaining F001-T2 wiring + T4 need a run-capable environment** (Android emulator on Windows, or Mac/iOS per ADR-0017) to boot-verify `Firebase.initializeApp`; plus a call on Android product flavors vs. Dart-only init for the native `google-services.json`/`plist`.
- **F001-T4** additionally needs Anonymous Auth + a Firestore DB enabled in `pawid-app-dev` first.

## Next recommended actions

1. **Finish F001-T2 on a device/emulator** — `flutterfire configure` (dev+prod) → `firebase_options_{dev,prod}.dart` (import with prefixes to dodge the `DefaultFirebaseOptions` clash); add `firebase_core`; wire `Firebase.initializeApp` off `envConfigProvider`; swap the `FakeAuthRepository` override in `main()` for a real `FirebaseAuthRepository` (`firebase_auth`). Boot-verify on the Android emulator.
2. **F001-T4** — enable Anonymous Auth + Firestore in `pawid-app-dev`; one authenticated write/read round-trip; confirm the doc in the console (AC3).
3. **F001-T6** — `.env.example`; walk onboarding §4–6 (fold in the off-PATH toolchain snag); answer **Q-007**; then tag `v0.0.1`.

## Open questions raised

- none.
