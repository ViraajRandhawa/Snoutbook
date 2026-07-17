# Progress Dashboard

> **Purpose:** The current-state snapshot — where the project stands right now, what blocks it, and the next actions. First thing read every session.
> **Class:** Derived (updated only via session-end protocol; pointers/status only) · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Roadmap](../05-planning/roadmap.md) · [Session Workflow](../00-meta/session-workflow.md)

*Last session: [2026-07-17-001](devlog/2026-07-17-001-m2-ai-pipeline.md)*

## Where we are

| | |
|---|---|
| **Phase** | **Beta-ready.** `main` is the only branch (all work merged, worktrees/branches deleted); app is **live** on real auth; release APK built; [Beta Testing Guide](../06-operations/beta-testing.md) written |
| **Active milestone** | [M0 Foundation](../05-planning/milestones/M0-foundation.md) — Dev OS + F-001 (T1, T3, T4, T5) done; T2 partial (env-switch seam + dev Firebase wired, prod/flavors deferred); ADR-0016 resolved |
| **Active features** | **M2 AI pipeline built ahead of sequence (2026-07-17):** [F-007](../05-planning/features/F-007-ai-service-foundation.md)/[F-008](../05-planning/features/F-008-dog-detection.md)/[F-009](../05-planning/features/F-009-breed-classification.md)/[F-010](../05-planning/features/F-010-embedding-and-search.md) — detect→embed→breed→FAISS→band **built & verified on real models**; only the bake-off (owner `field-v1`) + Cloud Run deploy (GCP) remain · [F-001](../05-planning/features/F-001-project-scaffolding.md) T2/T6 partial · [F-015](../05-planning/features/F-015-paw-pack-chats.md) **live**, T9/T10 open |
| **Milestones done** | 0 / 6 (M2 machinery built ahead; exits unmet — need `field-v1` + deploy) |
| **This week's focus** | **Collect `field-v1`** (~20 street dogs × 3–5 photos, ≥60% Indies) to run the bake-off (VQ1/Q-003) — the gate the whole roadmap turns on; hand the beta tester `app-release.apk` + the [guide](../06-operations/beta-testing.md) |

## Health

| Signal | State |
|---|---|
| Open S1/S2 bugs | 0 ([bugs](bugs.md)) |
| Toolchain | Flutter 3.44.6, gh, firebase-tools 15.23.0, flutterfire 1.4.0, gcloud, Python 3.11 — installed. `app` gates green (`flutter analyze` clean + **27 tests**); **web build green**; **`app-release.apk` built (53 MB, debug-signed)**. `ai-service` gates green: ruff + mypy (30 files) clean + **48 pytest**; real-model smoke PASS. ML stack (torch 2.5.1+cpu / torchvision / timm / faiss-cpu / Pillow) installed in `ai-service/.venv`; heavy deps in `requirements-ml.txt` (Docker), fast gate torch-free. Live rules probe **22/22** (2026-07-16). `gh` (ViraajRandhawa) + `firebase` (viraajrandhawa27@gmail.com) **logged in**. Note: `flutter`/`dart` at `~/scoop/apps/flutter/3.44.6/bin/` and `ai-service` python at `.venv/Scripts/` are **off the agent-shell PATH** — invoke by full path; ML runs on Windows need `KMP_DUPLICATE_LIB_OK=TRUE` (torch/faiss OpenMP clash — Windows-local only) |
| Top risks | [R-004](risks.md) Indie separability (resolves at M2 bake-off) · [R-001](risks.md) false-match safety — note beta scan is a **labelled mock** ([TD-BETA-AI](tech-debt.md)), no real matching yet |
| Overdue questions | none — Q-001 closed (Riverpod confirmed); Q-007 (M5, release platform) open |
| Budget | $0/mo (Firestore free tier; nothing else deployed) — [Costs](../06-operations/costs.md) |

## Top blockers

- **The bake-off (VQ1 / Q-003) needs `field-v1` — owner-collected photos.** The M2 pipeline is built and runs, but *can pretrained embeddings tell similar Indies apart?* is answered only by measurement on ~20 real street dogs × 3–5 photos (≥60% Indies, multi-day/angle). This is the roadmap's kill-or-commit gate; the machinery + harness (`scripts/smoke_pipeline.py`) are ready and waiting on the data. **Cannot be fabricated.**
- **The AI service can't deploy without GCP creds.** Dockerfile written but not built (no Docker daemon this session); Cloud Run deploy + real-Firestore `/index` need credentials (F007-T6 / F007-T4).
- **The nose overlay has never run on real hardware.** Web *preview* verified (2026-07-16); hold-steady auto-capture needs a camera stream. Needs an Android device/emulator or a Mac + iPhone.
- **iOS build needs a Mac.** The beta is iOS-ready but a `.ipa`/device run can only be produced on macOS (ADR-0017).

## Next 3 actions

1. **Collect `field-v1`** and run the bake-off — the highest-leverage next step: `scripts/smoke_pipeline.py <photos...>` already does self-ID; F010-T2 formalizes leave-one-out + hard-pair on that set and closes Q-003/Q-004. Everything downstream (M2 exit, M3 scan UX) waits on this answer.
2. **Deploy the AI service to Cloud Run (dev)** once creds are available — `docker build` the [Dockerfile](../../ai-service/Dockerfile) first (proof owed), then F007-T6; wires the real `/v1/analyze` the app's [MockRecognitionService](../../app/lib/data/ai_client/mock_recognition_service.dart) will eventually replace (F-011, M3).
3. **Hand over the beta** — `app-release.apk` + the [Beta Testing Guide](../06-operations/beta-testing.md), after one manual long-press check of the report/block/tombstone sheet on a device.

## Standing reminders

- **Remote is live:** [`ViraajRandhawa/PawID`](https://github.com/ViraajRandhawa/PawID) (private). `main` is seeded; work lands via PRs (env-switch = PR [#1](https://github.com/ViraajRandhawa/PawID/pull/1)). R-007 (total-loss) cleared. Never push feature work straight to `main`.
- Session start/end protocol: [Session Workflow](../00-meta/session-workflow.md) — the devlog entry is never skipped.
- State management is **Riverpod** ([ADR-0016](../02-architecture/decisions/ADR-0016-riverpod-state-management.md), Accepted): repository providers + `AsyncNotifier`s + `AsyncValue` rendering; override providers with fakes in tests (no Firebase).
- Primary device testing is **iOS via a Mac** ([ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)); Windows runs code + gates + Android-emulator smoke.
