# ADR-0001: The Development OS lives in-repo as Markdown, including all tracking

> **Purpose:** Records the decision to run the entire engineering knowledge system — docs, planning, and issue tracking — as Markdown in this repository.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [Documentation Architecture](../../00-meta/documentation-architecture.md) · [Session Workflow](../../00-meta/session-workflow.md)

## Decision

All project knowledge — specs, architecture, decisions, planning, bugs, risks, questions, debt, and session history — lives as Markdown in `docs/`, versioned with the code. No external tracker, wiki, or project-management tool is used in V1.

## Context

The project's governing constraint is: *nothing important exists outside the documentation; every session begins by loading it and ends by updating it.* Development is solo, session-based, and heavily AI-assisted — the AI's entire context each session is whatever the repository contains.

## Alternatives considered

### Option A — Markdown in-repo for everything (chosen)

- **Pros:** One source of truth, greppable and loadable by AI sessions in full; atomic commits couple code + docs + tracking; works offline; zero cost; diffs/history for free.
- **Cons:** No queries/dashboards beyond what we hand-maintain; discipline-dependent; merge friction if a team grows.

### Option B — GitHub Issues/Projects for tracking, Markdown for docs (rejected)

- **Pros:** Purpose-built tracking UX, labels, boards.
- **Cons:** Splits truth across two systems — precisely what the governing constraint forbids; issues are invisible to a session that only loads the repo; state drifts between systems.

### Option C — Notion/Confluence wiki (rejected)

- **Pros:** Rich editing, databases.
- **Cons:** Outside version control; not diffable with code; export lock-in; AI sessions can't load it natively.

## Trade-offs accepted

We give up tracker ergonomics (filtering, boards, notifications) and accept manual index maintenance, bounded by protocol (≤10-min session end) and registry design (single-file registries, [Documentation Architecture §5](../../00-meta/documentation-architecture.md#5-identifiers-and-naming)).

## Reasoning

For a solo, AI-assisted workflow, context locality dominates: the repo *is* the working memory. Every alternative reintroduces a second brain that can disagree with the first. [Principle 8](../../01-product/product-principles.md#8-simple-enough-to-maintain-alone) (maintainable alone) and the validation-over-perfection posture both point the same way.

## Consequences & long-term implications

Session protocol becomes load-bearing (skipping it corrupts state — mitigated by `CLAUDE.md` automation). Registries may outgrow single files (~50 open rows triggers a split). A future team may bolt GitHub Issues on top; if so, the repo remains canonical and issues become mirrors — that migration gets its own ADR.

## Reversibility

**Reversible with effort.** Markdown exports cleanly to any tracker. Trigger to revisit: >2 regular contributors, or registry files becoming the session bottleneck.
