# Repository Structure

> **Purpose:** Defines the monorepo layout — what lives where, and the rules that keep components independent.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [ADR-0002](../02-architecture/decisions/ADR-0002-monorepo.md) · [Coding Standards](coding-standards.md) · [Documentation Architecture](../00-meta/documentation-architecture.md)

One repository ([ADR-0002](../02-architecture/decisions/ADR-0002-monorepo.md)), four top-level concerns:

```
PawID/
├── README.md            front door
├── CLAUDE.md            AI session bootstrap (pointers only)
├── .gitignore
├── app/                 Flutter application        (created by `flutter create` in F-001)
├── ai-service/          Python FastAPI service     (created in F-001/F-007)
├── tools/               dev/ops scripts            (empty by design in V1)
└── docs/                the Development OS         (structure owned by documentation-architecture.md)
```

## `app/` (planned shape — reality lands in M0/M1)

Standard Flutter project; our structure lives under `lib/` and is specified in [Frontend Architecture § Folder plan](../02-architecture/frontend.md#folder-plan-inside-applib). Firebase config files (`google-services.json`, `firebase_options.dart` per environment) follow [Environments & Secrets](environments-and-secrets.md). Tests in `app/test/` mirror `lib/` paths.

## `ai-service/` (planned shape)

```
ai-service/
├── app/
│   ├── main.py            FastAPI app factory, /healthz
│   ├── api/               routers: analyze.py, index.py   (mirror api-spec.md 1:1)
│   ├── auth.py            Firebase ID-token verification dependency
│   ├── pipeline/          detector.py, breed.py, embedder.py, quality.py
│   ├── search/            faiss_index.py, ranker.py, bands.py
│   ├── firebase/          admin client, storage fetch, firestore writes
│   └── config.py          all tunables (thresholds, weights, model ids) — env-overridable
├── content/breeds/        curated breed JSONs (breed-knowledge-base.md)
├── scripts/               seed_breeds.py, backfill_embeddings.py (operational, idempotent)
├── tests/                 mirrors app/ paths
├── Dockerfile             weights pulled at build time (never in git)
├── requirements.txt       pinned (dependencies.md)
└── .env.example           every env var, dummy values (environments-and-secrets.md)
```

**M0 skeleton status (F001-T5, done 2026-07-13):** the walking skeleton exists as a subset — `app/main.py` (factory), `app/config.py`, `app/api/health.py` (`/v1/healthz`), `tests/`, plus `pyproject.toml` (ruff/mypy/pytest config) and `README.md`. `pipeline/`, `search/`, `firebase/`, `auth.py`, `content/`, `scripts/`, and the `Dockerfile` land with the AI pipeline (M2 / [F-007](../05-planning/features/F-007-ai-service-foundation.md)); dev tooling shares `requirements.txt` until F-007 splits it out.

## `tools/`

Empty in V1 by decision ([Documentation Architecture principle 5](../00-meta/documentation-architecture.md#1-design-principles)). First candidates when earned: docs link-checker, index generator, devlog scaffolder ([Future Ideas](../01-product/future-ideas.md#platform--engineering-ideas)).

## Rules

1. **Component roots are self-contained:** each of `app/` and `ai-service/` builds, tests, and runs from its own directory with its own toolchain. Nothing imports across component roots — the only bridges are the [API contract](../02-architecture/api-spec.md) and Firebase.
2. **Docs never live beside code.** Knowledge goes in `docs/` (placement table decides where); code comments explain *how this file works*, not *how the system works*.
3. **Generated artifacts never enter git:** builds, weights, indexes, `.dart_tool` — the `.gitignore` is the enforcement; extending it is routine, weakening it is a decision.
4. **Naming:** folders and files `snake_case` (Dart/Python convention) inside components; docs stay `kebab-case.md` ([Documentation Standards](../00-meta/documentation-standards.md#3-file-and-folder-naming)).
5. **New top-level folders are architectural changes** — decision-log line + this document updated in the same commit.
