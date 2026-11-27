# Devlog 2026-11-27-002: A deploy workflow that checks the guard first

> **Purpose:** Records development session 002 of 2026-11-27.
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [devlog 001](2026-11-27-001-spend-guard.md), [BUG-043](../bugs.md#bug-043), [DEPLOY.md](../../../deploy/modal/DEPLOY.md)

| Field | Value |
|---|---|
| **Date** | 2026-11-27 |
| **Session objective** | Let snoutbook-ai be deployed from GitHub Actions on the owner's yes, refusing to deploy when the spend guard couldn't work. |
| **Time spent** | ~30m |
| **Overall project progress** | unchanged; this is hosting |
| **Confidence level** | Medium. Tests and lint pass and the workflow parses; nothing has run against Modal yet (no token in this session, and the first run is the owner's call) |

## Tasks completed

- `.github/workflows/modal-deploy.yml`: `workflow_dispatch` only. Modal job tests → guard token check → `modal deploy deploy/modal/snoutbook_ai.py` → health check of `/v1/healthz`. Inputs for `BREED_GATE` and `LEARN_CONFIRMATIONS`.
- `deploy/modal/guard_check.py`: a small separate app (`snoutbook-guard-check`) whose function loads the real `snoutbook-guard` secret and reads billing the way `spend_guard` does. It raises, so `modal run` exits non-zero, when the read fails or the month is already over the stop line. It never stops anything.
- `spend_guard.check_before_deploy`, with 9 more tests (87 Modal job tests pass), including one that keeps the check's and the guard's `STOP_AT_USD` equal.
- DEPLOY.md: the workflow, its two secrets and the check.

## Features progressed

- none (hosting)

## Architecture changes

- none; see the decision log row of 2026-11-27.

## Files modified

- `.github/workflows/modal-deploy.yml` (new), `deploy/modal/guard_check.py` (new)
- `deploy/modal/spend_guard.py`, `deploy/modal/test_spend_guard.py`, `deploy/modal/DEPLOY.md`
- `docs/07-tracking/decision-log.md`, this entry, the devlog index

## Problems encountered → solutions

- **Problem:** a Modal secret's value can't be read back, so a runner can't run `modal billing summary` with the guard's token without keeping a second copy in GitHub. → **Solution:** check the stored secret where it is used: a container with `snoutbook-guard`, the same client and the same call as the guard.
- **Problem:** `modal run snoutbook_ai.py::...` would build every image of the app, the ML one included. → **Solution:** the check is its own app with a one-file image.

## Architectural decisions

- none beyond the decision log row

## Lessons learned

- none new

## Technical debt

- **Created:** `STOP_AT_USD` is written in two files (kept equal by a test).
- **Resolved:** none

## Current blockers

- The owner adds `MODAL_TOKEN_ID` and `MODAL_TOKEN_SECRET` as repository secrets. Each deploy then waits for his yes.

## Next recommended actions

1. Merge the workflow PR, add the two secrets, and run Modal deploy on `build/round5` when the owner says yes, to ship BUG-043's fix.
2. Watch the next hourly `spend_guard` run in `modal app logs snoutbook-ai`.
