# Session Workflow

> **Purpose:** The repeatable protocol that opens and closes every development session, so that no state ever lives only in memory.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Prompt Library](prompt-library.md) · [Devlog Template](templates/template-devlog.md) · [Dashboard](../07-tracking/dashboard.md)

A **session** is one continuous block of development work (human + AI). Sessions are the unit of execution; milestones are the unit of planning. `CLAUDE.md` at the repository root points AI sessions here automatically.

## 1. Session start (~5 minutes)

0. **Sync git first — before reading anything else.**

   ```bash
   git fetch --all --prune
   git status -sb                 # expect: clean tree, no ahead/behind
   git log --oneline HEAD..@{u}   # anything here? read it before you plan
   ```

   The tree must be **clean, and level with the remote in both directions** —
   nothing uncommitted in front, nothing unpulled behind — before any work
   starts. Three separate ways this has already cost this project real time:

   - **2026-07-28.** A session read every doc in `docs/` carefully, found an
     empty bug registry, reported it honestly, and spent hours hunting its own
     bugs — while a commit filing **sixteen findings, two of them S1s live in
     production**, sat unpulled on the remote. The whole session was planned
     against a state that was already stale. Reconciling afterwards cost more
     than the work it duplicated, and one of the "new" bugs it filed had already
     been measured and disproved by the session it could not see.
   - **2026-07-27.** A failed deploy revealed the live AI service was running
     code that existed **in no commit and no branch** — recovered by extracting
     layers out of a container image. `git log`, branches and grep all showed
     nothing, which is exactly what made it dangerous.
   - **2026-07-27.** Two different **ADR-0019**s were written a day apart on two
     machines, because neither session knew the other existed.

   If the tree is dirty, resolve that *first* — commit it, stash it, or
   understand it. Uncommitted work from a previous session is state nobody has
   recorded, and the docs you are about to trust do not describe it. If you are
   behind the remote, pull and **re-read the dashboard afterwards**: the state
   you were about to plan against may have just changed.

1. **Load state** — read, in order:
   1. [Dashboard](../07-tracking/dashboard.md) — current milestone, active features, top blockers, next actions
   2. [Roadmap](../05-planning/roadmap.md) → open the **active milestone** document
   3. The latest [devlog entry](../07-tracking/devlog/README.md) — what happened last time, what was recommended next
   4. [Open Questions](../07-tracking/open-questions.md) — anything blocking today's work?
2. **Set the objective** — one sentence, written down (it becomes the devlog entry's objective). Prefer the dashboard's "next actions"; deviating from them is fine but say why.
3. **Check preconditions** — the tasks you're about to do: are their dependencies done? If not, fix the plan first, not mid-implementation.

## 2. During the session

- Work in a branch when the change is non-trivial (`feat/F-011-scan-flow`); direct commits to `main` are acceptable solo for small, green changes — see [Git Workflow](../04-engineering/git-workflow.md).
- Tick task checkboxes in the feature doc **as they complete**, not at the end.
- The moment a decision is made, a shortcut taken, a bug found, or a question raised — capture it in the right place immediately (use the [placement table](documentation-architecture.md#6-placement-table--where-does-x-go)). Thirty seconds now beats archaeology later.

## 3. Session end (≤10 minutes — never skip, even for failed sessions)

In order:

1. **Feature docs** — checkboxes current; feature status updated (`Planned/Active/Done/Blocked`); new tasks discovered added with IDs.
2. **Milestone doc** — if a phase or exit criterion changed state.
3. **Registries** — new entries for debt taken, bugs found, questions raised, risks spotted; close resolved ones.
4. **Decision log** — one line per decision made today; ADR written (or stubbed as `Proposed`) for significant ones.
5. **Stable docs** — if architecture/data-model/API reality changed, update the canonical doc now, not "later."
6. **Dashboard** — refresh snapshot: milestone progress, blockers, **next 3 recommended actions** (this is tomorrow's starting point).
7. **Devlog entry** — copy [the template](templates/template-devlog.md), fill every field. Append-only afterward.
8. **Indexes** — if files were added: [INDEX.md](../INDEX.md) + relevant sub-index.
9. **Commit and push** — conventional messages. **Push even unfinished work**,
   on a branch if it is not green. An unpushed commit is invisible to the next
   session and to the other machine, which is the precondition for every
   collision in step 0. Finish by re-running `git status -sb` and confirming a
   clean tree level with the remote — the same check the next session opens
   with.

A failed or aborted session still gets steps 6–7 — a devlog entry saying what was attempted and why it stopped is the most valuable kind.

## 4. Weekly review (~15 minutes, first session of the week)

- Milestone: on track? Exit criteria still right? Status honest?
- [Roadmap](../05-planning/roadmap.md): position marker correct?
- [Risks](../07-tracking/risks.md): any likelihood/impact changed? Any triggers fired?
- [Tech debt](../07-tracking/tech-debt.md): anything now cheap to repay in passing?
- [Open questions](../07-tracking/open-questions.md): any now answerable? Any past their needed-by milestone?
- Pick the week's focus; write it in the dashboard.

## 5. Session types

| Type | Difference from standard flow |
|---|---|
| **Feature work** | Standard flow above |
| **Planning/design** | Output is docs (feature specs, ADRs) instead of code; same end protocol |
| **Bug fixing** | Start from [bugs.md](../07-tracking/bugs.md) triage instead of dashboard next-actions |
| **AI experimentation** | Results (metrics, observations) go to [Model Registry](../03-ai/model-registry.md) / [AI Roadmap](../03-ai/ai-roadmap.md); a negative result is still a result — record it |
| **Milestone review** | Run §4 + verify exit criteria against reality; tag `v0.x.0` on completion ([Git Workflow](../04-engineering/git-workflow.md)) |

Copy-paste prompts for each type live in the [Prompt Library](prompt-library.md).
