# Documentation Architecture

> **Purpose:** Defines how the Snoutbook Development Operating System is structured — which documents exist, what each owns, how they connect, and how they change.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Documentation Standards](documentation-standards.md) · [Session Workflow](session-workflow.md) · [ADR-0001](../02-architecture/decisions/ADR-0001-docs-as-code-development-os.md)

This document is the authority on **where information lives**. If two documents could hold the same fact, this document decides which one owns it.

## 1. Design principles

1. **Single source of truth, in-repo.** Every fact has exactly one canonical home; everything else links to it. Consequence: issue tracking, planning, and decisions live in this repository as Markdown — not in external tools (see [ADR-0001](../02-architecture/decisions/ADR-0001-docs-as-code-development-os.md)).
2. **Single responsibility per document.** Each document answers one question. The placement table (§6) resolves ambiguity.
3. **Link, don't repeat.** Cross-reference the canonical document instead of copying its content. Indexes hold pointers, never content.
4. **Four lifecycle classes** (§3) govern how each document may change.
5. **Protocol over tooling.** V1 has zero documentation tooling by deliberate choice — no build step, no generators, fully portable. "Derived" documents are maintained by the session-end protocol in [Session Workflow](session-workflow.md). Automation is logged in [Future Ideas](../01-product/future-ideas.md).
6. **Low ceremony, team-ready.** Tuned for a solo developer working with AI sessions (direct commits allowed, ≤10-minute session-end budget), but conventions scale to contributors without redesign.
7. **Traceability chain.** Vision → goals → roadmap → milestone → feature → task → devlog entry. Every task traces up to the vision; every session traces down to tasks.
8. **Git is the timestamp authority.** No manual "last updated" fields — they rot. `git log <file>` answers freshness.

## 2. The document tree

Nine numbered folders form a stable reading order. See [Index](../INDEX.md) for the annotated map of every file.

| Folder | Owns |
|---|---|
| `00-meta/` | The Development OS itself: this document, standards, session protocol, glossary, prompts, templates |
| `01-product/` | What we are building and why: vision, principles, scope, flows, screens, parked ideas |
| `02-architecture/` | How the system is built: overview, frontend, backend, data model, API contract, security, ADRs |
| `03-ai/` | **All** AI internals: pipeline, models, search, confidence, breed knowledge, AI future work |
| `04-engineering/` | How we work on code: repo structure, standards, git, testing, environments, errors, dependencies, onboarding |
| `05-planning/` | What we do when: roadmap, milestones, features with tasks |
| `06-operations/` | How it ships and runs: deployment, release checklist, costs |
| `07-tracking/` | The living state: dashboard, decision log, debt, limitations, bugs, questions, risks, devlog |
| `08-reference/` | External knowledge: reference material, dependency map |

**Ownership boundaries that prevent duplication:**

- `02-architecture/overview.md` shows only system context; every AI internal lives in `03-ai/`.
- [API Specification](../02-architecture/api-spec.md) owns the app↔AI-service contract; both sides link to it.
- Acceptance criteria live **only** inside feature documents; [Testing Strategy](../04-engineering/testing-strategy.md) defines how they become tests; the [Release Checklist](../06-operations/release-checklist.md) links to them, never copies.
- Statuses live in the [Dashboard](../07-tracking/dashboard.md) and in the feature/milestone docs themselves; indexes list IDs and titles only.

## 3. Lifecycle classes

Every document declares its class in its header block (format in [Documentation Standards](documentation-standards.md)).

| Class | Rule | Examples |
|---|---|---|
| **Permanent** | Write once; amend only via explicit decision. ADRs are immutable once Accepted — write a superseding ADR instead. Devlog entries are append-only after the session ends. | vision, product-principles, ADRs, devlog entries |
| **Stable** | Updated only when the thing described changes. Significant edits get a line in the [Decision Log](../07-tracking/decision-log.md). | architecture docs, data-model, api-spec, standards, testing-strategy, deployment |
| **Living** | Updated freely; expected to change every few sessions. | roadmap, milestones, features, registries, glossary, model-registry, costs |
| **Derived** | Pointer/status views only; must never hold canonical content. "Never edited manually" means: never edited outside the session-end protocol. | `INDEX.md`, `dashboard.md`, `decisions/README.md`, `features/README.md`, `devlog/README.md` |

**Generated documents:** none in V1, by design (principle 5). If `tools/` scripts later generate any document, it must carry a "GENERATED — do not edit" banner and this table gains a fifth class.

## 4. Knowledge graph

How information flows between documents:

```
vision ──► goals-and-metrics ──► roadmap ──► milestones ──► features ──► tasks ──► devlog entries
   product-principles ┈┈governs┈┈► every product and feature decision
   scope-v1 ┈┈constrains┈┈► roadmap & features
   user-flows ──► screens ──► features

architecture/overview ──► frontend / backend / 03-ai/* ──► data-model ──► api-spec
   ADRs ┈┈explain-why┈┈► architecture docs (which state only the current truth)
   decision-log ┈┈indexes┈┈► ADRs + small decisions

features (acceptance criteria) ──► testing-strategy ──► release-checklist
tech-debt / bugs / open-questions / risks ──► dashboard ◄── milestones (status)
devlog ┈┈records┈┈► everything that happened
INDEX ┈┈indexes┈┈► every document
```

Edge semantics:

- **feeds (──►)** — downstream content is derived from upstream; when upstream changes, check downstream.
- **governs / constrains (┈┈►)** — upstream limits what downstream may say; conflicts resolve upward.
- **explains-why** — ADRs record reasoning; architecture docs record only the current state. Never write history into architecture docs.
- **indexes / records** — pointer-only relationships; no canonical content flows.

No document may be an orphan: every document is linked from `INDEX.md` and carries an `Up:` link in its header.

## 5. Identifiers and naming

| Thing | Scheme | Example | Lives in |
|---|---|---|---|
| Architecture Decision Record | `ADR-####` (immutable) | `ADR-0007` | `02-architecture/decisions/` (one file each) |
| Feature | `F-###` | `F-011` | `05-planning/features/` (one file each) |
| Task | `F###-T#` checklist item | `F011-T3` | inside its feature document |
| Subtask | nested checkbox under its task | — | inside its feature document |
| Milestone | `M0`–`M5` | `M3` | `05-planning/milestones/` (one file each) |
| Bug | `BUG-###` | `BUG-002` | row in [bugs.md](../07-tracking/bugs.md) |
| Open question | `Q-###` | `Q-003` | row in [open-questions.md](../07-tracking/open-questions.md) |
| Risk | `R-###` | `R-001` | row in [risks.md](../07-tracking/risks.md) |
| Technical debt | `TD-###` | `TD-004` | row in [tech-debt.md](../07-tracking/tech-debt.md) |
| Devlog entry | `YYYY-MM-DD-NNN-slug.md` | `2026-07-13-001-…` | `07-tracking/devlog/` (one file each) |

Rationale: items that accumulate slowly and carry deep content (ADRs, features, milestones, devlogs) get one file each; high-churn small items (bugs, questions, risks, debt) are rows in a single registry file. This caps file sprawl at V1 scale. If any registry outgrows comfortable editing (~50 open rows), split it — record the change here and in the decision log.

## 6. Placement table — "where does X go?"

| Situation | Write it in |
|---|---|
| A significant technical decision was made | New ADR + one line in [decision-log.md](../07-tracking/decision-log.md) |
| A small decision was made (no ADR needed) | One line in [decision-log.md](../07-tracking/decision-log.md) |
| An idea outside V1 scope came up | [future-ideas.md](../01-product/future-ideas.md) — never into scope docs |
| Something is broken | Row in [bugs.md](../07-tracking/bugs.md) |
| We don't know the answer yet | Row in [open-questions.md](../07-tracking/open-questions.md) |
| A shortcut was taken to ship | Row in [tech-debt.md](../07-tracking/tech-debt.md) |
| A shortcoming is accepted for V1 (won't fix) | [known-limitations.md](../07-tracking/known-limitations.md) |
| Something could hurt the project later | Row in [risks.md](../07-tracking/risks.md) |
| A new term needs defining | [glossary.md](glossary.md) |
| A useful paper/dataset/doc was found | [reference-material.md](../08-reference/reference-material.md) |
| A schema or API contract changed | [data-model.md](../02-architecture/data-model.md) / [api-spec.md](../02-architecture/api-spec.md) + decision-log line |
| A screen changed or was added | [screens.md](../01-product/screens.md) + the owning feature doc |
| V1 scope must change | [scope-v1.md](../01-product/scope-v1.md) via an ADR — scope changes are always significant |
| A session happened | New devlog entry via [template](templates/template-devlog.md) |

## 7. Evolving this architecture

This document is Stable: change it only deliberately. Adding a document to an existing folder is routine (update `INDEX.md`). Adding a folder, a lifecycle class, or an ID scheme is an architectural change: record it in the decision log, and if it alters principles, write an ADR.
