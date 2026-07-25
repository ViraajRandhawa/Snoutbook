# Progress Dashboard

> **Purpose:** The current-state snapshot — where the project stands right now, what blocks it, and the next actions. First thing read every session.
> **Class:** Derived (updated only via session-end protocol; pointers/status only) · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Roadmap](../05-planning/roadmap.md) · [Session Workflow](../00-meta/session-workflow.md)

*Last session: [2026-07-23-002](devlog/2026-07-23-002-ai-service-cloud-run-deploy.md)*

## Where we are

| | |
|---|---|
| **Phase** | **M0 done (`v0.0.1`); M1 code-complete; M2's full pipeline merged into `main` (2026-07-19).** M1: real accounts, 4-step wizard with atomic completion, EXIF-stripping image pipeline, full profile, rules v1 emulator-tested (75 checks); rules deployed + auth providers enabled + a device now in the loop (owner, 2026-07-19). M2: `feat/M2-ai-pipeline` (built 2026-07-17, verified end-to-end on real models) reconciled onto `main`'s F-007 shell — detect → quality gate → embed → breed → FAISS search → band, all live behind the `/v1` contract. Only the `field-v1` bake-off (Q-003/Q-004) and the Cloud Run deploy (F007-T6) remain for the M2 exit |
| **Active milestone** | [M1 Registration](../05-planning/milestones/M1-registration.md) — code done, console/device blockers cleared 2026-07-19; real-dog registrations (`field-v1`) now unblocked. [M2 AI Core](../05-planning/milestones/M2-ai-core.md) — machinery complete; exits pending bake-off + deploy |
| **Active features** | [F-002](../05-planning/features/F-002-accounts-and-auth.md)/[F-003](../05-planning/features/F-003-dog-registration.md)/[F-004](../05-planning/features/F-004-photo-capture-upload.md)/[F-005](../05-planning/features/F-005-nose-print-capture.md)/[F-006](../05-planning/features/F-006-dog-profile.md) — code-complete, console-unblocked 2026-07-19 · [F-015](../05-planning/features/F-015-paw-pack-chats.md) — live; T10 (field) open · [F-007](../05-planning/features/F-007-ai-service-foundation.md)/[F-008](../05-planning/features/F-008-dog-detection.md)/[F-009](../05-planning/features/F-009-breed-classification.md)/[F-010](../05-planning/features/F-010-embedding-and-search.md) — built & verified on real models; deploy (T6) + bake-off remain |
| **Milestones done** | 1 / 6 (`v0.0.1`) |
| **This week's focus** | **2026-07-23: migrated to new Google account + Firebase projects** (`pawid-app-dev2`/`pawid-app-prod2`) — auth providers enabled + tested, billing linked (Blaze), and the AI service is now **actually deployed and live** on Cloud Run (`pawid-ai-dev`, real models, public, verified end-to-end with a real Firebase token — see [decision-log](decision-log.md), [F007-T6](../05-planning/features/F-007-ai-service-foundation.md)). Remaining: point the app at the real endpoint (currently still on `MockRecognitionService`), and **register real street dogs** to build `field-v1` for the M2 bake-off (Q-003/Q-004) — the roadmap's kill-or-commit gate |

## Health

| Signal | State |
|---|---|
| Open S1/S2 bugs | 0 ([bugs](bugs.md)) |
| Toolchain | Flutter 3.44.6, gh, firebase-tools 15.23.0, flutterfire 1.4.0, gcloud, Python 3.11, **Docker 29.5.2** (Docker Desktop, was stopped — now running) — all installed & logged in (`gh`: ViraajRandhawa; `firebase`/`gcloud`: **defectivevortex@gmail.com** (migrated 2026-07-23, was viraajrandhawa27@gmail.com), project `pawid-app-dev2`). `app` gates green (`flutter analyze` clean, tests green, web build green). `ai-service` — the merged pipeline re-verified 2026-07-19: `pytest` 48/48, `ruff`/`mypy` clean, real-model smoke PASS (self-ID top-1, band `high`); **Docker image built** (`pawid-ai-dev:latest`, weights baked in, ~2.2 GB) and boots correctly up to the Firestore client (needs GCP credentials, which Cloud Run provides automatically — local-only gap). ML stack (torch/torchvision/timm/faiss-cpu) lives in `requirements-ml.txt`, kept out of the fast torch-free test gate. Rules suite 75/75 (hermetic emulator, pre-merge). Note: `flutter`/`dart` and ai-service's venv are **off the agent-shell PATH** — invoke by full path |
| Top risks | [R-004](risks.md) Indie separability — **resolves at the M2 bake-off**, now unblocked now that registration is console-live · [R-001](risks.md) false-match safety — real pipeline exists but is **unevaluated on `field-v1`**; treat matches as unverified until the bake-off publishes numbers |
| Overdue questions | none — Q-001 closed (Riverpod confirmed); Q-007 (M5, release platform) open |
| Budget | Blaze plan active on `pawid-app-dev2`; `pawid-ai-dev` deployed to Cloud Run with `--min-instances 0` (scales to zero, no idle cost) — [Costs](../06-operations/costs.md) |

## Top blockers

- **`field-v1` doesn't exist yet.** The bake-off (VQ1/Q-003/Q-004) needs ~20 real street dogs × 3–5 photos, ≥60% Indies, multi-day/angle. Everything that used to block this (rules, auth, billing, the AI service itself) is now live on `pawid-app-dev2` — nothing but the walk itself blocks this now. **This is the actual reason data collection is needed** — see F-010/Model Registry: V1 uses pretrained embedders as-is ([ADR-0006](../02-architecture/decisions/ADR-0006-pretrained-models-only.md), no fine-tuning); `field-v1` isn't training data, it's (a) the evaluation set that proves *which* pretrained embedder actually separates similar Indies, and (b) simply the registered-dog gallery itself — a scan is a 1:N search against dogs that were previously registered, so an unregistered dog can never be "recognized" no matter how good the model is.
- **The app still calls `MockRecognitionService`, not the real deployed endpoint.** `pawid-ai-dev` (`https://pawid-ai-dev-176910634345.asia-south1.run.app`) is live, real-model, and verified working — the app just isn't wired to it yet (F-011, M3).
- **Confidence thresholds are still uncalibrated placeholders** ([TD-003](tech-debt.md)) — real accuracy is unknown and unproven until the `field-v1` bake-off runs. Do not present current results as validated identification.

## Next 3 actions

1. **Register real street dogs** with the wizard — starts `field-v1`; needed before Q-003/Q-004 can be closed.
2. **Wire the app to the real `/v1/analyze` endpoint** (F-011, M3), replacing `MockRecognitionService`.
3. Once enough `field-v1` data exists, run the **M2 bake-off** (Q-003/Q-004) to actually calibrate thresholds ([TD-003](tech-debt.md)) — this is the step that turns "the pipeline runs" into "the pipeline is accurate."

## Standing reminders

- **Remote:** [`ViraajRandhawa/PawID`](https://github.com/ViraajRandhawa/PawID) (private). `main` is the only branch, local and remote (last consolidated 2026-07-19).
- Session start/end protocol: [Session Workflow](../00-meta/session-workflow.md) — the devlog entry is never skipped.
- State management is **Riverpod** ([ADR-0016](../02-architecture/decisions/ADR-0016-riverpod-state-management.md), Accepted): repository providers + `AsyncNotifier`s + `AsyncValue` rendering; override providers with fakes in tests (no Firebase).
- Primary device testing is **iOS via a Mac** ([ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)); Windows runs code + gates + Android smoke; Linux containers run the full gate suite incl. the rules emulator.
