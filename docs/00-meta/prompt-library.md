# Prompt Library

> **Purpose:** Copy-paste prompts that start each session type consistently, so AI-assisted sessions always load the right context and end with the right updates.
> **Class:** Living · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Session Workflow](session-workflow.md) · [Templates](templates/)

`CLAUDE.md` already bootstraps AI sessions automatically. These prompts add intent. Improve them whenever a session stumbles — a prompt that caused a bad session is a bug in this file.

## P-01 · Start a standard session

```text
Start a Snoutbook session. Follow docs/00-meta/session-workflow.md §1:
read the dashboard, the roadmap + active milestone, the latest devlog entry,
and open questions. Then propose a one-line session objective based on the
dashboard's next actions, and wait for my confirmation before implementing.
```

## P-02 · Implement a feature (or continue one)

```text
Session objective: work on F-0__ (<name>).
Read docs/05-planning/features/F-0__-*.md fully, plus every doc its header
links as Related. Confirm all dependency features/tasks are Done.
Work task by task in ID order; tick checkboxes as tasks complete; follow
docs/04-engineering/coding-standards.md. Stop and ask before deviating from
the spec — spec changes must be written back to the feature doc first.
```

## P-03 · Record an architectural decision

```text
We need to decide: <question>.
Draft an ADR using docs/00-meta/templates/template-adr.md as ADR-00__ with
status Proposed. Compare at least 2 real alternatives with trade-offs, make
an opinionated recommendation, state reversibility and long-term implications.
Add a line to docs/07-tracking/decision-log.md and link any related Q-### item.
```

## P-04 · Triage and fix bugs

```text
Bug session. Read docs/07-tracking/bugs.md; list Open bugs by severity and
propose an order. For the bug we pick: reproduce it first, then fix, then
add a regression test per docs/04-engineering/testing-strategy.md, then
update the bug row (status, fix commit/PR reference).
```

## P-05 · AI experiment

```text
AI experiment session: <hypothesis, e.g. "MegaDescriptor separates similar
Indies better than DINOv2-S on our field set">.
Read docs/03-ai/embedding-and-search.md, model-registry.md, ai-roadmap.md.
Define the evaluation before running anything (dataset, metric, threshold
for success). Afterwards record results in model-registry.md — including
negative results — and update ai-roadmap.md / open questions accordingly.
```

## P-06 · End the session

```text
End the session. Execute docs/00-meta/session-workflow.md §3 completely:
feature checkboxes & statuses, milestone state, registries, decision log,
stable docs if reality changed, dashboard (with next 3 actions), devlog
entry from the template, index updates, conventional commit(s).
Show me the devlog entry before committing.
```

## P-07 · Weekly review

```text
Weekly review per docs/00-meta/session-workflow.md §4: milestone health,
roadmap position, risk changes, cheap debt repayments, answerable open
questions. Output: updated dashboard with this week's focus.
```

## P-08 · Documentation consistency audit

```text
Audit the Dev OS: find broken relative links, orphan documents missing from
INDEX.md, header blocks violating docs/00-meta/documentation-standards.md,
duplicated content that should be a link, and registry rows whose status is
stale. Report first; fix only after I confirm.
```
