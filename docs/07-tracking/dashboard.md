# Progress Dashboard

> **Purpose:** The current-state snapshot — where the project stands right now, what blocks it, and the next actions. First thing read every session.
> **Class:** Derived (updated only via session-end protocol; pointers/status only) · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Roadmap](../05-planning/roadmap.md) · [Session Workflow](../00-meta/session-workflow.md)

*Last session: [2026-07-19-001](devlog/2026-07-19-001-merge-m2-ai-pipeline.md)*

## Where we are

| | |
|---|---|
| **Phase** | **M0 done (`v0.0.1`); M1 code-complete; M2's full pipeline merged into `main` (2026-07-19).** M1: real accounts, 4-step wizard with atomic completion, EXIF-stripping image pipeline, full profile, rules v1 emulator-tested (75 checks); rules deployed + auth providers enabled + a device now in the loop (owner, 2026-07-19). M2: `feat/M2-ai-pipeline` (built 2026-07-17, verified end-to-end on real models) reconciled onto `main`'s F-007 shell — detect → quality gate → embed → breed → FAISS search → band, all live behind the `/v1` contract. Only the `field-v1` bake-off (Q-003/Q-004) and the Cloud Run deploy (F007-T6) remain for the M2 exit |
| **Active milestone** | [M1 Registration](../05-planning/milestones/M1-registration.md) — code done, console/device blockers cleared 2026-07-19; real-dog registrations (`field-v1`) now unblocked. [M2 AI Core](../05-planning/milestones/M2-ai-core.md) — machinery complete; exits pending bake-off + deploy |
| **Active features** | [F-002](../05-planning/features/F-002-accounts-and-auth.md)/[F-003](../05-planning/features/F-003-dog-registration.md)/[F-004](../05-planning/features/F-004-photo-capture-upload.md)/[F-005](../05-planning/features/F-005-nose-print-capture.md)/[F-006](../05-planning/features/F-006-dog-profile.md) — code-complete, console-unblocked 2026-07-19 · [F-015](../05-planning/features/F-015-paw-pack-chats.md) — live; T10 (field) open · [F-007](../05-planning/features/F-007-ai-service-foundation.md)/[F-008](../05-planning/features/F-008-dog-detection.md)/[F-009](../05-planning/features/F-009-breed-classification.md)/[F-010](../05-planning/features/F-010-embedding-and-search.md) — built & verified on real models; deploy (T6) + bake-off remain |
| **Milestones done** | 1 / 6 (`v0.0.1`) |
| **This week's focus** | **Register real street dogs** (rules/auth/device are now unblocked) to build `field-v1`, then run the M2 bake-off (Q-003/Q-004) — the roadmap's kill-or-commit gate. In parallel: Cloud Run deploy (F007-T6) now that Docker + `gcloud` are available |

## Health

| Signal | State |
|---|---|
| Open S1/S2 bugs | 0 ([bugs](bugs.md)) |
| Toolchain | Flutter 3.44.6, gh, firebase-tools 15.23.0, flutterfire 1.4.0, gcloud, Python 3.11, **Docker 29.5.2** — all installed & logged in (`gh`: ViraajRandhawa; `firebase`/`gcloud`: viraajrandhawa27@gmail.com, project `pawid-app-dev`). `app` gates green (`flutter analyze` clean, tests green, web build green). `ai-service` — the merged pipeline: `ruff`/`mypy` clean, real-model smoke (`scripts/smoke_pipeline.py`) previously PASS on the branch; **re-run owed post-merge** to confirm the reconciled tree is still green end-to-end. ML stack (torch/torchvision/timm/faiss-cpu) lives in `requirements-ml.txt`, kept out of the fast torch-free test gate. Rules suite 75/75 (hermetic emulator, pre-merge). Note: `flutter`/`dart` and ai-service's venv are **off the agent-shell PATH** — invoke by full path |
| Top risks | [R-004](risks.md) Indie separability — **resolves at the M2 bake-off**, now unblocked now that registration is console-live · [R-001](risks.md) false-match safety — real pipeline exists but is **unevaluated on `field-v1`**; treat matches as unverified until the bake-off publishes numbers |
| Overdue questions | none — Q-001 closed (Riverpod confirmed); Q-007 (M5, release platform) open |
| Budget | $0/mo (Firestore free tier). Cloud Run + Cloud Storage will require billing once deployed/provisioned — [Costs](../06-operations/costs.md) |

## Top blockers

- **`field-v1` doesn't exist yet.** The bake-off (VQ1/Q-003/Q-004) needs ~20 real street dogs × 3–5 photos, ≥60% Indies, multi-day/angle. Rules + auth + a device are now in place (2026-07-19) — nothing but the walk itself blocks this now.
- **Post-merge re-verification owed.** `feat/M2-ai-pipeline`'s tests (48 passing) and smoke script were last proven on its own branch, before reconciling onto `main`'s F-007 shell (orphaned shell-only files removed: `app/auth.py`, `app/api/models.py`, `app/firebase/`, `app/logging_setup.py` + their tests). Run `pytest` + `smoke_pipeline.py` on the merged tree before trusting it.
- **AI service still not deployed to Cloud Run (F007-T6).** Docker and `gcloud` are now available in this environment (unlike the earlier daemon-less dev container), so this is unblocked — build the image and run `gcloud run deploy`.

## Next 3 actions

1. **Re-verify the merged `ai-service` tree** — `pytest` + `scripts/smoke_pipeline.py` on a real photo, to confirm the F-007/008/009/010 reconciliation didn't silently break anything.
2. **Register real street dogs** with the wizard now that rules/auth/device are live — starts `field-v1`; needed before Q-003/Q-004 can be closed.
3. **Deploy the AI service to Cloud Run (dev)** — `docker build` the [Dockerfile](../../ai-service/Dockerfile), then `gcloud run deploy pawid-ai-dev`; confirm `/healthz` + `/v1/analyze` against the spec (AC1–AC3).

## Standing reminders

- **Remote:** [`ViraajRandhawa/PawID`](https://github.com/ViraajRandhawa/PawID) (private). Work lands via PRs; never push feature work straight to `main`. This session's work: branch `claude/app-development-continuation-hb8rqv` (F-007 service shell).
- Session start/end protocol: [Session Workflow](../00-meta/session-workflow.md) — the devlog entry is never skipped.
- State management is **Riverpod** ([ADR-0016](../02-architecture/decisions/ADR-0016-riverpod-state-management.md), Accepted): repository providers + `AsyncNotifier`s + `AsyncValue` rendering; override providers with fakes in tests (no Firebase).
- Primary device testing is **iOS via a Mac** ([ADR-0017](../02-architecture/decisions/ADR-0017-ios-first-testing.md)); Windows runs code + gates + Android smoke; Linux containers run the full gate suite incl. the rules emulator.
