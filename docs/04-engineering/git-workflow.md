# Git Workflow

> **Purpose:** Defines branching, commit conventions, tagging, and the issue-tracking strategy — how change flows through version control.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Session Workflow](../00-meta/session-workflow.md) · [ADR-0001](../02-architecture/decisions/ADR-0001-docs-as-code-development-os.md) · [ADR-0015](../02-architecture/decisions/ADR-0015-versioning-scheme.md)

Model: **trunk-based, solo-tuned, team-ready.** `main` is always coherent (docs match code, both toolchains pass); ceremony scales with change size, not ritual.

## Branching

| Change | Where |
|---|---|
| Small, green, low-risk (doc edits, config tweaks, small fixes) | Directly on `main` — allowed while solo |
| Feature work | `feat/F-011-scan-flow` (feature ID + slug) |
| Bug fixes | `fix/BUG-003-scan-timeout` |
| Docs-only larger work | `docs/api-spec-v1-revision` |
| Chores/tooling | `chore/ci-setup` |

Branches are short-lived (days, not weeks); merge = fast-forward or squash, keep history readable; delete after merge. **When contributors join:** direct-to-`main` ends, PRs become mandatory, review required — that flip is a decision-log line, not a redesign.

## Commits — Conventional Commits

```
<type>(<scope>): <imperative summary ≤ 72 chars>

<body: why, not what — when the diff doesn't speak for itself>
```

- **Types:** `feat`, `fix`, `docs`, `chore`, `refactor`, `test`, `perf`.
- **Scope** = component or feature ID when it sharpens meaning: `feat(F-011): wire scan result bands`, `fix(ai-service): reject zero-byte uploads`.
- Reference IDs in the body where relevant (`Closes BUG-003`, `Part of F-010`).
- Docs updated *because of* a code change belong in the same commit (atomicity is the monorepo's point — [ADR-0002](../02-architecture/decisions/ADR-0002-monorepo.md)).
- Commit compiling, analyzed, tested states; "WIP" commits stay on branches and get squashed.

## Tags & releases

Per [ADR-0015](../02-architecture/decisions/ADR-0015-versioning-scheme.md): milestone completion → annotated tag `v0.M.0` (message = one-line milestone summary + link to milestone doc); V1 release → `v1.0.0` after the [Release Checklist](../06-operations/release-checklist.md) passes. Tags are created during milestone review ([Session Workflow §5](../00-meta/session-workflow.md#5-session-types)).

## Issue tracking

**In-repo Markdown registries are the tracker** ([ADR-0001](../02-architecture/decisions/ADR-0001-docs-as-code-development-os.md)): work items = tasks in feature docs; defects = [bugs.md](../07-tracking/bugs.md); unknowns = [open-questions.md](../07-tracking/open-questions.md); shortcuts = [tech-debt.md](../07-tracking/tech-debt.md). "Filing an issue" = adding a row in the right registry, in the commit where you found it. GitHub Issues, if the repo gains a remote and collaborators, would mirror — never replace — the registries (its own ADR when real).

## Remote & backup

A private GitHub remote should exist from M0 (F-001 task) — solo work with no remote is one disk failure from zero. Push at least at session end. No force-pushes to `main`; branch force-push is fine before merge.

## Everyday recipes

```bash
git checkout -b feat/F-003-dog-registration      # start feature work
git commit -m "feat(F-003): registration wizard step state"  # small, frequent
git checkout main && git merge --squash feat/F-003-dog-registration   # or ff-merge
git tag -a v0.1.0 -m "M1 Registration complete"  # milestone review
```

Never: rebase/rewrite pushed `main` history · commit weights/secrets/build artifacts (`.gitignore` is the guard, [Environments & Secrets](environments-and-secrets.md) the policy) · merge red states to `main`.
