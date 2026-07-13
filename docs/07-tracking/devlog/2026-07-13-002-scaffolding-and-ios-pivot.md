# Devlog 2026-07-13-002: Scaffolding + iOS-first pivot

> **Purpose:** Records development session 002 of 2026-07-13.
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [F-001](../../05-planning/features/F-001-project-scaffolding.md) · [ADR-0017](../../02-architecture/decisions/ADR-0017-ios-first-testing.md) · [M0](../../05-planning/milestones/M0-foundation.md)

| Field | Value |
|---|---|
| **Date** | 2026-07-13 |
| **Session objective** | Begin M0 engineering: install the toolchain, build the walking skeleton (F-001), and pivot the docs to iOS-first testing |
| **Time spent** | ~1 extended AI-assisted session |
| **Overall project progress** | M0 in progress — Dev OS + F-001 T1/T5 done; 0 / 6 milestones complete |
| **Confidence level** | High — in the skeleton (verified green end-to-end); Medium — in the iOS/Firebase paths, which stayed unexercised this session (no Mac / Firebase projects yet) |

## Tasks completed

- **F001-T1** — `flutter create` in `app/` (iOS+Android only), folder-plan skeleton (`core/`,`data/`,`data/ai_client/`,`features/`), project `analysis_options.yaml`; `flutter analyze` clean + placeholder widget test passes.
- **F001-T5** — `ai-service/` FastAPI walking skeleton: app factory, `config.py`, `GET /v1/healthz` (matches [api-spec](../../02-architecture/api-spec.md)); `ruff`/`mypy`/`pytest` all green; real `uvicorn app.main:app` → `/v1/healthz` returns 200 with the contract shape.
- **Toolchain install** (owner-approved): Flutter 3.44.6, `gh`, `firebase-tools` 15.23.0, `flutterfire_cli` 1.4.0, `gcloud`; Python 3.11 venv for the service.
- **iOS-first documentation pivot** — new [ADR-0017](../../02-architecture/decisions/ADR-0017-ios-first-testing.md), [Q-007](../open-questions.md), decision-log line, and ~13 platform-assumption docs updated.
- **Git housekeeping** — per owner request, history is being reset to a single fresh initial commit (see below).

## Features progressed

- **F-001 Project scaffolding:** Planned → **Active** (T1, T5 of 6 tasks done; T2/T4 blocked on Firebase, T3 next).

## Architecture changes

- **New [ADR-0017](../../02-architecture/decisions/ADR-0017-ios-first-testing.md)** (Accepted): iOS-first development testing via Mac builds; dev + gates on Windows; amends ADR-0003's dev/test workflow. Release/market sequencing deliberately deferred to Q-007.
- **[repository-structure.md](../../04-engineering/repository-structure.md)** gained an M0-skeleton-status note reconciling the ai-service planned shape with the (subset) reality.
- Platform assumptions updated across onboarding, environments-and-secrets, scope-v1, overview, testing-strategy, known-limitations, M0/M1/M5, F-002.

## Files modified

- **New code:** `ai-service/` (`app/`, `tests/`, `pyproject.toml`, `requirements.txt`, `.env.example`, `README.md`); `app/` (full Flutter project; `lib/main.dart`, `test/widget_test.dart`, `analysis_options.yaml`, `lib/` folder-plan `.gitkeep`s). Removed `app/.gitkeep`, `ai-service/.gitkeep`.
- **Docs:** ADR-0017; decision-log; open-questions (Q-007); ADR index; INDEX; onboarding; environments-and-secrets; scope-v1; overview; known-limitations; testing-strategy; M0/M1/M5; F-001/F-002; repository-structure; dashboard; this devlog. (git holds the authoritative list.)

## Problems encountered → solutions

- **`py -3.11` → "No suitable Python runtime found"** (only 3.14 registered with the py launcher). → Created the venv with the uv-managed CPython 3.11.15; recorded the snag in [Onboarding](../../04-engineering/onboarding.md).
- **`scoop install flutter` → "Couldn't find manifest"** then a **transient DNS failure** to `storage.googleapis.com`. → The `extras` bucket wasn't added (added it); the DNS error cleared on retry (connectivity verified first).
- **Flutter not on PATH in-session after scoop install.** → Called `flutter.bat`/`dart.bat` by full path; recorded the "open a new terminal" snag.
- **ruff B008** on FastAPI `Depends()` in a default arg → switched to the `Annotated[...]` dependency pattern.
- **mypy false "unexpected keyword argument" on a pydantic aliased model** → added the `pydantic.mypy` plugin; also set ruff isort `known-first-party = ["app"]` so `app.*` groups consistently.

## Architectural decisions

- **ADR-0017** (iOS-first dev testing, **Accepted**) + its decision-log line. Amends ADR-0003's workflow; release/market target reopened as **Q-007**.

## Lessons learned

- The "iOS-first" instruction is a **testing/dev-loop** change, not a market change. Separating *test platform* (iOS) from *release/market platform* (India is Android-heavy) via Q-007 avoided silently flipping the release target — a doc edit that would have quietly contradicted the product's context.
- Windows toolchain reality diverged from the written onboarding (`py -3.11` absent, scoop PATH lag). The snag table earned its keep the same session it was first exercised.

## Technical debt

- **Created:** none formally. Two documented, benign items: dev tooling shares `ai-service/requirements.txt` until [F-007](../../05-planning/features/F-007-ai-service-foundation.md) adds the Dockerfile (noted in the file); a Starlette/httpx `TestClient` deprecation warning (non-failing).
- **Resolved:** none.

## Current blockers

- **F001-T2 / T4 need the Firebase projects** `pawid-dev` + `pawid-prod` — interactive `firebase login` + project creation is an owner action. CLIs are installed and ready.

## Next recommended actions

1. Create Firebase projects `pawid-dev` + `pawid-prod` (`asia-south1`); run F001-T2 `flutterfire configure`.
2. **F001-T3** — Riverpod `ProviderScope` + `go_router` auth-gate + one fake `AsyncNotifier` flow + a provider-override widget test → confirms **ADR-0016** (Q-001).
3. **F001-T4** — authenticated Firestore round-trip against `pawid-dev`; answer **Q-007**.

## Open questions raised

- **Q-007** — Release/market platform sequencing now that dev testing is iOS-first (iOS-first, Android-first for the Android-heavy market, or both). Needed by M5.
