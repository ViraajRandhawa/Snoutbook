# Progress Dashboard

> **Purpose:** The current-state snapshot — where the project stands right now, what blocks it, and the next actions. First thing read every session.
> **Class:** Derived (updated only via session-end protocol; pointers/status only) · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Roadmap](../05-planning/roadmap.md) · [Session Workflow](../00-meta/session-workflow.md)

*Last session: [2026-07-25-001](devlog/2026-07-25-001-field-test-fixes.md)*

## Where we are

| | |
|---|---|
| **Phase** | **M0 done (`v0.0.1`); M1 code-complete; M2's full pipeline merged into `main` (2026-07-19).** M1: real accounts, 4-step wizard with atomic completion, EXIF-stripping image pipeline, full profile, rules v1 emulator-tested (75 checks); rules deployed + auth providers enabled + a device now in the loop (owner, 2026-07-19). M2: `feat/M2-ai-pipeline` (built 2026-07-17, verified end-to-end on real models) reconciled onto `main`'s F-007 shell — detect → quality gate → embed → breed → FAISS search → band, all live behind the `/v1` contract. Only the `field-v1` bake-off (Q-003/Q-004) and the Cloud Run deploy (F007-T6) remain for the M2 exit |
| **Active milestone** | [M1 Registration](../05-planning/milestones/M1-registration.md) — code done, console/device blockers cleared 2026-07-19; real-dog registrations (`field-v1`) now unblocked. [M2 AI Core](../05-planning/milestones/M2-ai-core.md) — machinery complete; exits pending bake-off + deploy |
| **Active features** | [F-002](../05-planning/features/F-002-accounts-and-auth.md)/[F-003](../05-planning/features/F-003-dog-registration.md)/[F-004](../05-planning/features/F-004-photo-capture-upload.md)/[F-005](../05-planning/features/F-005-nose-print-capture.md)/[F-006](../05-planning/features/F-006-dog-profile.md) — code-complete, console-unblocked 2026-07-19 · [F-015](../05-planning/features/F-015-paw-pack-chats.md) — live; T10 (field) open · [F-007](../05-planning/features/F-007-ai-service-foundation.md)/[F-008](../05-planning/features/F-008-dog-detection.md)/[F-009](../05-planning/features/F-009-breed-classification.md)/[F-010](../05-planning/features/F-010-embedding-and-search.md) — built, verified on real models, **deployed to Cloud Run** (F007-T6 done); bake-off remains · [F-011](../05-planning/features/F-011-scan-and-identify.md) — Active, T1 partial (real `/v1/analyze` call wired; MID lineup/scan-records/duplicate-guard/tests still open) |
| **Milestones done** | 1 / 6 (`v0.0.1`) |
| **This week's focus** | **2026-07-23:** migrated to new Google account + Firebase projects, deployed the AI service to Cloud Run, wired the app's scan flow to it (`MockRecognitionService` gone). **2026-07-25:** first real field test on the Mac/Xcode build surfaced two real issues, both fixed same-day — [BUG-002](bugs.md) (quality-gate rejections showed a generic error instead of a helpful message) and an over-eager auto-capture that fired on any held-still scene, not dogs specifically ([TD-BETA-NOSE](tech-debt.md), now manual-capture only). A Google Sign-In crash is still open, waiting on an Xcode crash log. All code pushed, single `main` branch. **Register real street dogs** to build `field-v1` for the M2 bake-off (Q-003/Q-004) — the roadmap's kill-or-commit gate |

## Health

| Signal | State |
|---|---|
| Open S1/S2 bugs | 0 ([bugs](bugs.md)) |
| Toolchain | Flutter 3.44.6, gh, firebase-tools 15.23.0, flutterfire 1.4.0, gcloud, Python 3.11, **Docker 29.5.2** (Docker Desktop, was stopped — now running) — all installed & logged in (`gh`: ViraajRandhawa; `firebase`/`gcloud`: **defectivevortex@gmail.com** (migrated 2026-07-23, was viraajrandhawa27@gmail.com), project `pawid-app-dev2`). `app` gates green (`flutter analyze` clean, tests green, web build green). `ai-service` — the merged pipeline re-verified 2026-07-19: `pytest` 48/48, `ruff`/`mypy` clean, real-model smoke PASS (self-ID top-1, band `high`); **Docker image built** (`pawid-ai-dev:latest`, weights baked in, ~2.2 GB) and boots correctly up to the Firestore client (needs GCP credentials, which Cloud Run provides automatically — local-only gap). ML stack (torch/torchvision/timm/faiss-cpu) lives in `requirements-ml.txt`, kept out of the fast torch-free test gate. Rules suite 75/75 (hermetic emulator, pre-merge). Note: `flutter`/`dart` and ai-service's venv are **off the agent-shell PATH** — invoke by full path |
| Top risks | [R-004](risks.md) Indie separability — **resolves at the M2 bake-off**, now unblocked now that registration is console-live · [R-001](risks.md) false-match safety — real pipeline exists but is **unevaluated on `field-v1`**; treat matches as unverified until the bake-off publishes numbers |
| Overdue questions | none — Q-001 closed (Riverpod confirmed); Q-007 (M5, release platform) open |
| Budget | Blaze plan active on `pawid-app-dev2`; `pawid-ai-dev` deployed to Cloud Run with `--min-instances 0` (scales to zero, no idle cost) — [Costs](../06-operations/costs.md) |

## Top blockers

- **`field-v1` doesn't exist yet.** The bake-off (VQ1/Q-003/Q-004) needs ~20 real street dogs × 3–5 photos, ≥60% Indies, multi-day/angle. Everything that used to block this (rules, auth, billing, the AI service, the app's client wiring) is now live — nothing but the walk itself blocks this now. **This is the actual reason data collection is needed** — see F-010/Model Registry: V1 uses pretrained embedders as-is ([ADR-0006](../02-architecture/decisions/ADR-0006-pretrained-models-only.md), no fine-tuning); `field-v1` isn't training data, it's (a) the evaluation set that proves *which* pretrained embedder actually separates similar Indies, and (b) simply the registered-dog gallery itself — a scan is a 1:N search against dogs that were previously registered, so an unregistered dog can never be "recognized" no matter how good the model is.
- **Confidence thresholds are still uncalibrated placeholders** ([TD-003](tech-debt.md)) — real accuracy is unknown and unproven until the `field-v1` bake-off runs. Do not present current results as validated identification.
- **F-011 is only a minimal slice** — the real `/v1/analyze` call works, but there's no scan-record persistence (T7), no MID candidate-lineup UI (T5, just a single top-candidate card), no duplicate-guard (T8). Fine for field-validating the embedder; not feature-complete for M3's exit.
- **Google Sign-In crashes on iOS** (hard exit, no error) — unresolved. A `GIDClientID` hypothesis was checked against the actual `firebase_auth` plugin source and disproven (that plugin uses `FIROAuthProvider`, not native `GIDSignIn`). Needs an actual Xcode crash log to diagnose — guessing further isn't productive.

## Next 3 actions

1. **Get the Xcode crash log for Google Sign-In** so it can be diagnosed from evidence instead of guesses.
2. **Register real street dogs** with the wizard on the Mac/Xcode build — starts `field-v1`; needed before Q-003/Q-004 can be closed. Scan camera is now manual-capture and shows honest messages, so this should be usable.
3. Once enough `field-v1` data exists, run the **M2 bake-off** (Q-003/Q-004) to actually calibrate thresholds ([TD-003](tech-debt.md)) — this is the step that turns "the pipeline runs" into "the pipeline is accurate."

## Standing reminders

- **Remote:** [`ViraajRandhawa/PawID`](https://github.com/ViraajRandhawa/PawID) (private). `main` is the only branch, local and remote (confirmed 2026-07-23, all work pushed).
- Session start/end protocol: [Session Workflow](../00-meta/session-workflow.md) — the devlog entry is never skipped.
- State management is **Riverpod** ([ADR-0016](../02-architecture/decisions/ADR-0016-riverpod-state-management.md), Accepted): repository providers + `AsyncNotifier`s + `AsyncValue` rendering; override providers with fakes in tests (no Firebase).
- Primary device testing is **iOS via a Mac** ([ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)); Windows runs code + gates + Android smoke; Linux containers run the full gate suite incl. the rules emulator.
