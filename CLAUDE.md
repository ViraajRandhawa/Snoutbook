# CLAUDE.md — Session Bootstrap

Snoutbook: Flutter + Supabase (since 2026-12; Firebase is read-only until deletion) + Python/FastAPI AI service on berry; an app giving dogs (especially Indian community dogs) a persistent digital identity. `docs/` is the single source of truth for everything.

## At the start of every session, sync git BEFORE reading anything

```bash
git fetch --all --prune
git status -sb                 # expect: clean tree, no ahead/behind
git log --oneline HEAD..@{u}   # unpulled commits? read them before planning
```

**The tree must be clean and level with the remote — nothing uncommitted in front, nothing unpulled behind — before any work starts.** The docs below describe the state of the *repo*, and they cannot describe commits you have not fetched or changes nobody committed. This has bitten this project three times: a whole session planned against a bug registry that was empty locally while sixteen findings (two S1s, live in production) sat unpulled; a deployed service running code that was in no commit and no branch; and two different ADR-0019s written a day apart on two machines. If you are behind, pull first and **re-read the dashboard afterwards**. Full rationale: `docs/00-meta/session-workflow.md` § 1.

This project is worked on from **two machines** (Windows and a Mac, [ADR-0017](docs/02-architecture/decisions/ADR-0017-ios-first-testing.md)). Assume the other one has been busy.

## Then read, in this order

1. `docs/07-tracking/dashboard.md` — where the project stands, top blockers, next actions
2. `docs/05-planning/roadmap.md` — then open the **active milestone** it points to
3. The latest entry in `docs/07-tracking/devlog/` — what happened last session
4. `docs/07-tracking/open-questions.md` — decisions waiting to be made

Then state a one-line session objective and follow `docs/00-meta/session-workflow.md`.

## At the end of every session

Run the session-end protocol in `docs/00-meta/session-workflow.md` (§ Session End). Never skip the devlog entry, and **never end on an unpushed commit or a dirty tree** — finish with `git status -sb` showing clean and level. Unfinished work goes on a branch and gets pushed anyway; work that exists only on one machine is work the next session will collide with or redo.

## Hard rules

- **Never edit an Accepted ADR** (`docs/02-architecture/decisions/`). Write a new ADR that supersedes it.
- **Devlog entries are append-only** once a session ends.
- **Don't duplicate information.** Link to the canonical document. If unsure where something goes, use the placement table in `docs/00-meta/documentation-architecture.md`.
- **Derived docs** (`docs/INDEX.md`, dashboard, the three sub-indexes) hold pointers/status only, never canonical content. Update them when adding files.
- Record every significant decision in `docs/07-tracking/decision-log.md`; significant architectural ones get an ADR.
- Conventional Commits (`feat:`, `fix:`, `docs:`, `chore:`); branch names like `feat/F-011-scan-flow`. See `docs/04-engineering/git-workflow.md`.
- V1 scope is locked by `docs/01-product/scope-v1.md`. New ideas go to `docs/01-product/future-ideas.md`, not into scope.

## Canonical homes (most-used)

| Topic | Document |
|---|---|
| Data schemas | `docs/02-architecture/data-model.md` |
| AI service API contract | `docs/02-architecture/api-spec.md` |
| Identification pipeline | `docs/03-ai/identification-pipeline.md` |
| Feature specs & tasks | `docs/05-planning/features/` |
| Full map of all docs | `docs/INDEX.md` |
