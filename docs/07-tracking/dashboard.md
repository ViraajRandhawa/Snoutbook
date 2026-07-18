# Progress Dashboard

> **Purpose:** The current-state snapshot — where the project stands right now, what blocks it, and the next actions. First thing read every session.
> **Class:** Derived (updated only via session-end protocol; pointers/status only) · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Roadmap](../05-planning/roadmap.md) · [Session Workflow](../00-meta/session-workflow.md)

*Last session: [2026-07-18-001](devlog/2026-07-18-001-f007-service-shell.md)*

## Where we are

| | |
|---|---|
| **Phase** | **M0 done (`v0.0.1`); M1 code-complete; M2's F-007 service shell code-built ahead (2026-07-18).** M1: real accounts, 4-step wizard with atomic completion, EXIF-stripping image pipeline, full profile, rules v1 emulator-tested (75 checks). M2: the AI service grown from a health-check skeleton to a contract-complete FastAPI shell — all `/v1` routes with spec-exact Pydantic models, Firebase-token auth (dev toggle), error envelope + JSON logging, lazy Firebase admin layer, Dockerfile, 47 tests. Pipeline is stubbed behind `STUB_PIPELINE` until F-008/9/10 |
| **Active milestone** | [M1 Registration](../05-planning/milestones/M1-registration.md) — code done; remaining: rules deploy + console providers (owner), device verification (ADR-0017), field work. **M2 code started early** ([F-007](../05-planning/features/F-007-ai-service-foundation.md) shell) because M1's remainder is all owner/field/device work |
| **Active features** | [F-002](../05-planning/features/F-002-accounts-and-auth.md) · [F-003](../05-planning/features/F-003-dog-registration.md) · [F-004](../05-planning/features/F-004-photo-capture-upload.md) · [F-005](../05-planning/features/F-005-nose-print-capture.md) · [F-006](../05-planning/features/F-006-dog-profile.md) — code-complete 2026-07-17 · [F-015](../05-planning/features/F-015-paw-pack-chats.md) — live; T10 (field) open · [F-007](../05-planning/features/F-007-ai-service-foundation.md) — shell code-complete 2026-07-18; T6 deploy remains |
| **Milestones done** | 1 / 6 (`v0.0.1`) |
| **This week's focus** | Owner: deploy rules → enable providers → rebuild APK → register real dogs (starts `field-v1`). Code: F-007 deploy (T6) then **F-008 detector** (first real pipeline stage, replaces the analyze stub) |

## Health

| Signal | State |
|---|---|
| Open S1/S2 bugs | 0 ([bugs](bugs.md)) |
| Toolchain | Gates green on a **fresh Linux container** (2026-07-18): Flutter — `analyze` clean, **59 tests**, `build web` green; **ai-service — `ruff` clean, `mypy` 15 files, `pytest` 47 tests** (up from 2); **rules suite 75/75** (`npm run test:rules`, hermetic emulator). Flutter 3.44.6; ai-service deps split into `requirements.txt` (runtime) + `requirements-dev.txt`. Owner's Windows box unchanged |
| Top risks | **Deployed rules ≠ repo rules** until the owner deploys (new wizard writes would be denied live — top blocker) · [R-004](risks.md) Indie separability (M2 bake-off) · [R-001](risks.md) false-match safety — beta scan is still a labelled mock ([TD-BETA-AI](tech-debt.md)) |
| Overdue questions | none — Q-007 (M5, release platform) open |
| Budget | $0/mo (Firestore free tier). Note: Cloud Storage (TD-BETA-PHOTO) will require enabling billing when provisioned — [Costs](../06-operations/costs.md) |

## Top blockers

- **Rules v1 not deployed.** The repo's `firestore.rules` (photos subcollection, dog updates) is emulator-verified but the live project still runs the old rules — the new wizard/profile-edit writes **fail against the live backend** until `firebase deploy --only firestore:rules` runs (owner credential). Then smoke-check with `node tools/probe_chat_rules.js`.
- **Auth providers off.** Email/Password + Google are coded but disabled in the console; guest sign-in carries the app meanwhile.
- **No device on hand.** Camera permissions, wizard-on-device, and F-002's device ACs need a physical phone (iPhone via Mac per ADR-0017, or Android for the interim APK path).
- **AI service not deployed (F007-T6).** The F-007 shell is code-complete + gate-green but has never been built into an image or deployed — no Docker daemon in the dev container. First `gcloud builds submit` / `gcloud run deploy` (owner credentials) proves AC1–AC3 and the Deployment blueprint.

## Next 3 actions

1. **Owner console pass (~10 min):** deploy rules → live probe → enable Email/Password (Google when OAuth consent is configured).
2. **Rebuild `app-release.apk`** and register 2–3 real street dogs with the new wizard — one walk covers F-003 AC1, F005-T5's first field notes, and starts `field-v1`.
3. **Code: continue M2.** Deploy the F-007 shell (T6), then start **F-008 (dog detection + quality gate)** — the first real pipeline stage, replacing the analyze stub behind `STUB_PIPELINE` per the [identification pipeline](../03-ai/identification-pipeline.md#stage-1--detection--quality-gate).

## Standing reminders

- **Remote:** [`ViraajRandhawa/PawID`](https://github.com/ViraajRandhawa/PawID) (private). Work lands via PRs; never push feature work straight to `main`. This session's work: branch `claude/app-development-continuation-hb8rqv` (F-007 service shell).
- Session start/end protocol: [Session Workflow](../00-meta/session-workflow.md) — the devlog entry is never skipped.
- State management is **Riverpod** ([ADR-0016](../02-architecture/decisions/ADR-0016-riverpod-state-management.md), Accepted): repository providers + `AsyncNotifier`s + `AsyncValue` rendering; override providers with fakes in tests (no Firebase).
- Primary device testing is **iOS via a Mac** ([ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)); Windows runs code + gates + Android smoke; Linux containers run the full gate suite incl. the rules emulator.
