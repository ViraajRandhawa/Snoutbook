# Planning System

> **Purpose:** Explains how planning works — the hierarchy, statuses, estimation scale, and cadence — so every plan document reads the same way.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Roadmap](roadmap.md) · [Feature Index](features/README.md) · [Session Workflow](../00-meta/session-workflow.md)

## The hierarchy

```
Vision (why)                       01-product/vision.md
  └─ Roadmap (what order)          roadmap.md — the single sequence M0 → M5
      └─ Milestones (what proves)  milestones/M#.md — goal + exit criteria
          └─ Phases (what first)   ordered feature groups INSIDE each milestone doc
              └─ Features (what)   features/F-###.md — scope, ACs, DoD
                  └─ Tasks (how)   checklist items F###-T# inside the feature doc
                      └─ Subtasks  nested checkboxes under a task
                          └─ Sessions (when) — execution; each ends in a devlog entry
```

Traceability runs both ways: any task answers "why do I exist" by walking up; any milestone answers "what's left" by walking down. Work that fits no feature is **milestone-level work** (listed in the milestone doc) — setup, calibration, audits.

## Statuses & fields

Status vocabulary is defined once in [Documentation Standards §4](../00-meta/documentation-standards.md#4-status-vocabulary-defined-once-used-everywhere) (`Planned/Active/Done/Blocked/Deferred`, `P1/P2/P3`, `S/M/L`). Conventions on top:

- **One milestone Active at a time.** Focus is the scarce resource; parallel milestones are self-deception at team size 1.
- **≤ 2 features Active at a time.** A third Active feature means one of the first two is silently Blocked — mark it honestly.
- **Complexity `L` is a smell:** split the feature or its tasks before starting it.
- **Priorities are per-milestone:** P1 = milestone cannot exit without it; P2 = should ship with it; P3 = opportunistic.

## Estimation

Sessions are the planning currency (S ≈ ½ session, M ≈ 1, L ≈ 2+). No hour estimates, no velocity theater — after a few milestones the devlog *is* the empirical velocity record.

## Cadence

| Ritual | When | Defined in |
|---|---|---|
| Session start/end protocol | every session | [Session Workflow](../00-meta/session-workflow.md) §1/§3 |
| Weekly review (≈ sprint boundary) | first session of the week | §4 — milestone health, risks, week's focus into dashboard |
| Milestone review | on exit-criteria completion | §5 — verify criteria against reality, tag `v0.#.0`, activate next milestone |

We deliberately run **milestones + weekly reviews instead of formal sprints**: solo capacity varies too much for fixed-scope iterations, and the weekly review provides the retro/replan beat sprints exist for.

## Changing plans

Plans are living documents — reshuffling tasks, re-prioritizing features, and splitting work are routine session-end edits. Two changes are *not* routine: moving a feature across milestones (decision-log line + both milestone docs) and anything that changes [Scope V1](../01-product/scope-v1.md) (ADR, per that document's rules).
