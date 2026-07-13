# ADR-0002: Single repository for app, AI service, and docs

> **Purpose:** Records the decision to keep the Flutter app, the Python AI service, and the Development OS in one repository.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [Repository Structure](../../04-engineering/repository-structure.md) · [ADR-0001](ADR-0001-docs-as-code-development-os.md)

## Decision

One repository with top-level `app/` (Flutter), `ai-service/` (FastAPI), `docs/` (Dev OS), `tools/`. No submodules, no separate docs repo.

## Context

Two deployables in different languages, one developer, and a documentation system that must always describe the code sitting next to it. The [API contract](../api-spec.md) couples both deployables; contract changes should be reviewable as one diff.

## Alternatives considered

### Option A — Monorepo (chosen)

- **Pros:** Atomic cross-cutting changes (API contract + client + server + docs in one commit); one clone = full context for AI sessions; single issue/decision space; no version skew between docs and code.
- **Cons:** Mixed toolchains in one tree (mitigated: each component is self-contained in its folder); repo grows larger; CI (later) needs path filtering.

### Option B — Repo per component (app / ai-service / docs) (rejected)

- **Pros:** Independent permissions, smaller clones, per-repo CI simplicity.
- **Cons:** Contract changes span 2–3 PRs that can land out of order; docs describing code they don't live with rot faster; triple bookkeeping for a solo dev; AI sessions lose cross-component context.

## Trade-offs accepted

We accept a polyglot tree and future CI path-filtering complexity in exchange for atomicity and context locality.

## Reasoning

Every force in this project (solo dev, AI sessions loading the repo, doc-code coupling, one API contract) rewards colocation. Splitting repos buys isolation we don't need at costs we'd pay immediately.

## Consequences & long-term implications

Branch names carry component context via feature IDs (`feat/F-011-scan-flow`); [Repository Structure](../../04-engineering/repository-structure.md) keeps component roots independent so extraction stays cheap. Deploys are already independent per component ([Deployment](../../06-operations/deployment.md)).

## Reversibility

**Easily reversible.** `git filter-repo` extracts any folder with history. Trigger: a second team owning one component, or open-sourcing a single piece.
