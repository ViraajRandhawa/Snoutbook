# Devlog 2026-07-19-001: Merge M2 AI pipeline into main

> **Purpose:** Records development session 001 of 2026-07-19.
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [F-007](../../05-planning/features/F-007-ai-service-foundation.md) · [F-008](../../05-planning/features/F-008-dog-detection.md) · [F-009](../../05-planning/features/F-009-breed-classification.md) · [F-010](../../05-planning/features/F-010-embedding-and-search.md) · [M2](../../05-planning/milestones/M2-ai-core.md)

| Field | Value |
|---|---|
| **Date** | 2026-07-19 |
| **Session objective** | Owner reported rules deployed, auth providers enabled, and a device now in the loop; asked for a status check, then to reconcile the previously unmerged `feat/M2-ai-pipeline` branch into `main` and delete it |
| **Time spent** | ~1 AI session |
| **Overall project progress** | M0 done (1/6, `v0.0.1`); M1 code-complete, console/device blockers cleared by the owner; M2's full pipeline (F-007/008/009/010) now merged to `main`, gate-green |
| **Confidence level** | High in the reconciled code (48 pytest, `ruff`, `mypy` all clean post-merge); Low on whether the pipeline actually separates similar Indies — unevaluated until the `field-v1` bake-off |

## Tasks completed

- Discovered `feat/M2-ai-pipeline` (built 2026-07-17 off an older `main`, never merged) contained a full real implementation of F-007/008/009/010 — detection, quality gate, embedding, breed classification, FAISS search — independently built alongside the stub-only F-007 shell that had since been merged to `main` via PR #4.
- Merged the branch into `main`. Both sides had rebuilt F-007 from scratch with different architectures; resolved by keeping the branch's version everywhere they conflicted, since it's the superset (ships the real pipeline, not just the contract). Deleted the now-orphaned shell-only files with no equivalent in the kept architecture: `app/auth.py`, `app/api/models.py`, `app/firebase/__init__.py`, `app/firebase/admin.py`, `app/logging_setup.py`, and their tests (`test_auth.py`, `test_analyze.py`, `test_index.py`, `test_errors.py`, `test_firebase_admin.py`).
- Fixed a devlog numbering collision: two independent sessions had both claimed `2026-07-17-001` (one per divergent branch). Renamed the pipeline-branch one to `2026-07-17-002-m2-ai-pipeline.md` and updated all references.
- Re-verified the reconciled tree: `pytest` 48/48 passed, `ruff check` clean, `mypy` clean on 28 files.
- Deleted `feat/M2-ai-pipeline` (merged, no longer needed) and the two remote `claude/*` session branches, which were confirmed fully merged/ancestors of `main` already.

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
- **AI service still not deployed to Cloud Run (F007-T6).** Unlike the earlier dev-container sessions, this environment has both `gcloud` (authenticated, project `pawid-app-dev`) and Docker available — deploy is technically unblocked, just not yet done.
- **Post-merge smoke test owed.** `pytest`/`ruff`/`mypy` all pass, but `scripts/smoke_pipeline.py` (real-model, real-image run) hasn't been re-run since the merge — it was only proven on the original branch.

## Next recommended actions

1. Re-run `scripts/smoke_pipeline.py` against a real photo on the merged tree to confirm the reconciliation didn't silently break the real pipeline path.
2. Register real street dogs to build `field-v1`, now that rules/auth/device are live.
3. Deploy the AI service to Cloud Run (dev) — `docker build` + `gcloud run deploy pawid-ai-dev` — since credentials and Docker are both available in this environment.

## Open questions raised

- none
