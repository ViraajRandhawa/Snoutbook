# F-NNN: <Feature name>

> **Purpose:** Specifies the <name> feature: scope, tasks, and acceptance criteria.
> **Class:** Living · **Status:** Planned | Active | Done | Blocked | Deferred
> **Milestone:** [M#](../milestones/M#-slug.md) · **Priority:** P1 | P2 | P3 · **Complexity:** S | M | L · **Type:** product | technical
> **Up:** [Feature Index](README.md) · **Related:** <flows, screens, architecture docs, ADRs>

<!-- TEMPLATE — copy into docs/05-planning/features/F-NNN-slug.md, fill every field, add a row
     to the feature index. Links are destination-relative (they resolve from features/). -->

## Purpose

Why this feature exists — the user or system need it satisfies, traced to [Goals](../../01-product/goals-and-metrics.md).

## User story

As a <user>, I want <capability>, so that <outcome>. (For technical features: the system capability enabled.)

## Scope

**In:** …
**Out:** … (link [Future Ideas](../../01-product/future-ideas.md) where applicable)

## Dependencies

- Requires: F-### (status), external prerequisites (accounts, models, hardware)
- Required by: F-###

## UX references

[User flow §](../../01-product/user-flows.md) · [Screens §](../../01-product/screens.md)

## Tasks

<!-- IDs FNNN-T#. Subtasks are nested checkboxes. Order = suggested implementation order.
     Every task: purpose implicit in its name; blockers marked "⛔ blocked by …". -->

- [ ] **FNNN-T1** — <task> *(complexity S/M/L)*
  - [ ] <subtask>
- [ ] **FNNN-T2** — <task> *(S/M/L)*

## Acceptance criteria

<!-- Observable, testable statements. These drive tests (see Testing Strategy) and the release checklist. -->

- [ ] AC1: Given <state>, when <action>, then <observable result>.
- [ ] AC2: …

## Definition of Done

- [ ] All tasks checked; all acceptance criteria demonstrably pass
- [ ] Tests written per [Testing Strategy](../../04-engineering/testing-strategy.md) and green
- [ ] Affected canonical docs updated (data model, API spec, screens, …)
- [ ] No new lint warnings; error/empty/loading states handled per [Errors & Logging](../../04-engineering/errors-and-logging.md)
- [ ] Demoed end-to-end on a real device (product features)
- [ ] Feature index row + milestone doc updated; debts/limitations created honestly

## Risks & mitigations

- <risk> → <mitigation> (promote to [risks.md](../../07-tracking/risks.md) if it outlives this feature)

## Expected outcome

What is observably true about the product when this feature is Done.
