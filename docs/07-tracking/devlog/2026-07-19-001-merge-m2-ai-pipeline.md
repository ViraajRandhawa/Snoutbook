# Devlog 2026-07-19-001: Merge M2 AI pipeline into main

> **Purpose:** Records development session 001 of 2026-07-19.
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [F-007](../../05-planning/features/F-007-ai-service-foundation.md) · [F-008](../../05-planning/features/F-008-dog-detection.md) · [F-009](../../05-planning/features/F-009-breed-classification.md) · [F-010](../../05-planning/features/F-010-embedding-and-search.md) · [M2](../../05-planning/milestones/M2-ai-core.md)

| Field | Value |
|---|---|
| **Date** | 2026-07-19 |
| **Session objective** | Owner reported rules deployed, auth providers enabled, and a device now in the loop; asked for a status check, then to reconcile the previously unmerged `feat/M2-ai-pipeline` branch into `main` and delete it, and to deploy the AI service to Cloud Run (F007-T6) |
| **Time spent** | ~1 AI session |
| **Overall project progress** | M0 done (1/6, `v0.0.1`); M1 code-complete, console/device blockers cleared by the owner; M2's full pipeline (F-007/008/009/010) now merged to `main`, gate-green, Docker image built; Cloud Run deploy blocked on billing |
| **Confidence level** | High in the reconciled code (48 pytest, `ruff`, `mypy` all clean post-merge, real-model smoke test PASS); Low on whether the pipeline actually separates similar Indies — unevaluated until the `field-v1` bake-off |

## Tasks completed

- Discovered `feat/M2-ai-pipeline` (built 2026-07-17 off an older `main`, never merged) contained a full real implementation of F-007/008/009/010 — detection, quality gate, embedding, breed classification, FAISS search — independently built alongside the stub-only F-007 shell that had since been merged to `main` via PR #4.
- Merged the branch into `main`. Both sides had rebuilt F-007 from scratch with different architectures; resolved by keeping the branch's version everywhere they conflicted, since it's the superset (ships the real pipeline, not just the contract). Deleted the now-orphaned shell-only files with no equivalent in the kept architecture: `app/auth.py`, `app/api/models.py`, `app/firebase/__init__.py`, `app/firebase/admin.py`, `app/logging_setup.py`, and their tests (`test_auth.py`, `test_analyze.py`, `test_index.py`, `test_errors.py`, `test_firebase_admin.py`).
- Fixed a devlog numbering collision: two independent sessions had both claimed `2026-07-17-001` (one per divergent branch). Renamed the pipeline-branch one to `2026-07-17-002-m2-ai-pipeline.md` and updated all references.
- Re-verified the reconciled tree: `pytest` 48/48 passed, `ruff check` clean, `mypy` clean on 28 files.
- Deleted `feat/M2-ai-pipeline` (merged, no longer needed) and the two remote `claude/*` session branches, which were confirmed fully merged/ancestors of `main` already.
- Re-ran `scripts/smoke_pipeline.py` on the merged tree: self-identification 1/1 correct, band `high`, top score 1.0 — confirms the merge didn't silently break the real pipeline.
- Attempted F007-T6 (Cloud Run deploy). Docker Desktop was installed but not running — started it. Built `pawid-ai-dev:latest` (torch/torchvision + baked model weights, ~2.2 GB); confirmed the app boots correctly up to Firestore client init (fails locally only for lack of GCP credentials in the container — a local-only gap, since Cloud Run supplies credentials via its attached service account). Actual `gcloud run deploy` is blocked: `pawid-app-dev` has no billing account linked, and Cloud Run requires billing even for free-tier usage. This needs the owner to link a billing account in the console — a payment-method step outside what a session should do unattended.

## Features progressed

- F-007: shell-only (stub pipeline) → **real pipeline shipped**; deploy (T6) still remains.
- F-008/F-009/F-010: Planned → **built & verified on real models** (per the branch's own smoke test); not yet re-run post-merge with a real image, and not yet evaluated on `field-v1`.

## Architecture changes

- `ai-service/app/` settles on the `feat/M2-ai-pipeline` shape: `app/admin/` (Firestore/Storage clients + in-memory fake), `app/deps.py` (auth + rate limiter), `app/api/schemas.py`, `app/logging_config.py`, `app/pipeline/{base,detection,gate,embedding,breed,breed_labels,ranking,real,registry,stub}.py`, `app/search/index.py` (FAISS), `app/service.py` (pipeline builder). The parallel shell architecture from PR #4 (`app/auth.py`, `app/api/models.py`, `app/firebase/`, `app/logging_setup.py`) is gone.

## Files modified

- 64 files changed across `ai-service/` (pipeline modules, tests, Dockerfile, requirements) and `docs/` (F-007/008/009/010, M2 milestone, dashboard, decision-log, devlog index).

## Problems encountered → solutions

- **Problem:** merging `feat/M2-ai-pipeline` produced ~20 add/add and content conflicts across `ai-service/app/` — not a normal merge, since both branches independently rebuilt the same feature from a shared ancestor. → **Solution:** treated it as an architecture decision rather than a line-by-line merge — resolved every conflict to the branch's version (the superset), then explicitly deleted the shell-only files the kept architecture doesn't need, rather than leaving dead code around.
- **Problem:** the devlog numbering collision (two `2026-07-17-001` files) surfaced only because both branch histories merged into one timeline. → **Solution:** renumbered the incoming one to `002` and fixed every cross-reference (`M2-ai-core.md`, `decision-log.md`, `devlog/README.md`).

## Architectural decisions

- One decision-log line (2026-07-19): `feat/M2-ai-pipeline` reconciled onto `main`, superseding the F-007 shell.

## Lessons learned

- An agent session that starts from an older `main` and never re-syncs can produce a large, fully-tested, seemingly-mergeable branch that actually duplicates work already merged elsewhere. Worth checking for stray unmerged branches at session start, not just at cleanup time.

## Technical debt

- **Created:** none.
- **Resolved:** none (the shell-only F-007 files were dead code from a superseded implementation, not debt being paid down).

## Current blockers

- **`field-v1` doesn't exist yet.** Rules/auth/device are now unblocked (owner, 2026-07-19); nothing but the actual dog-registration walk blocks the M2 bake-off now.
- **`pawid-app-dev` has no billing account linked.** The Cloud Run deploy is otherwise ready (image built, boots correctly) but `gcloud run deploy` will fail without billing enabled — owner action only.

## Next recommended actions

1. Link a billing account to `pawid-app-dev` in the GCP console, then `gcloud services enable run.googleapis.com artifactregistry.googleapis.com` and `gcloud run deploy pawid-ai-dev --source ai-service`; verify `/healthz` + `/v1/analyze` against the spec (AC1–AC3).
2. Register real street dogs to build `field-v1`, now that rules/auth/device are live.
3. Once deployed, point the app's `MockRecognitionService` at the real `/v1/analyze` endpoint (F-011, M3).

## Open questions raised

- none
