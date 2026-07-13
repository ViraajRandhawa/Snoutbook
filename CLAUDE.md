# CLAUDE.md — Session Bootstrap

PawID: Flutter + Firebase + Python/FastAPI app giving dogs (especially Indian community dogs) a persistent digital identity. `docs/` is the single source of truth for everything.

## At the start of every session, read in this order

1. `docs/07-tracking/dashboard.md` — where the project stands, top blockers, next actions
2. `docs/05-planning/roadmap.md` — then open the **active milestone** it points to
3. The latest entry in `docs/07-tracking/devlog/` — what happened last session
4. `docs/07-tracking/open-questions.md` — decisions waiting to be made

Then state a one-line session objective and follow `docs/00-meta/session-workflow.md`.

## At the end of every session

Run the session-end protocol in `docs/00-meta/session-workflow.md` (§ Session End). Never skip the devlog entry.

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
