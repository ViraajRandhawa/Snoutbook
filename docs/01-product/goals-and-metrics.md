# Goals & Success Metrics

> **Purpose:** Defines what Version 1 must achieve, the questions it must answer, and the numbers that tell us whether it worked.
> **Class:** Living · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Vision](vision.md) · [Roadmap](../05-planning/roadmap.md) · [Scope V1](scope-v1.md)

## V1 goals

1. **Prove the loop:** a dog registered by one person is reliably identified when scanned by another — the ["Meet Bruno" moment](../00-meta/glossary.md#product-terms) — in real Indian street conditions, not just demos.
2. **Prove the motivation:** people voluntarily register community dogs and complete the flow (photos + nose print + details) without incentives.
3. **Establish the identity foundation:** every registered dog has a durable profile (photos, nose print, breed estimate, temperament, ear-notch status) that survives beyond the encounter.
4. **Stay maintainable:** one developer can operate and evolve the whole system ([Principle 8](product-principles.md#8-simple-enough-to-maintain-alone)).

## Validation questions

V1 is an experiment. It must answer:

| # | Question | Answered by |
|---|---|---|
| VQ1 | Can visual embeddings distinguish *individual* similar-looking Indies in the field? | M2 field evaluation ([M2](../05-planning/milestones/M2-ai-core.md)), match metrics below |
| VQ2 | Will strangers complete a ~2-minute registration for a dog they don't own? | Registration funnel metrics |
| VQ3 | Does "scan → meet" feel magical enough that people scan repeatedly? | Scan volume + repeat usage |
| VQ4 | Are phone-captured nose prints good enough to matter later? | Capture quality review ([ADR-0009](../02-architecture/decisions/ADR-0009-nose-print-capture-now.md)) |

## Success metrics

Targets are for the **pilot**: one neighborhood/campus, ~8 weeks after M5 beta. Measured via Firestore counts and scan records — no analytics SDK in V1 ([Scope](scope-v1.md)).

### Identification quality (the make-or-break numbers)

| Metric | Definition | Target |
|---|---|---|
| Field top-1 accuracy | Scans of registered dogs where the correct dog is the top result in `high`/`mid` band | ≥ 80% |
| False-match rate | Scans shown a `high`-confidence profile that is the wrong dog | ≤ 2% |
| No-dog rejection | Photos without a dog correctly rejected by the quality gate | ≥ 95% |
| Scan latency | Capture → result, p50 (warm service) | ≤ 10 s |

### Adoption & behavior

| Metric | Definition | Target |
|---|---|---|
| Registered dogs | Dogs with complete profiles in pilot area | ≥ 50 |
| Registration completion | Started registrations that finish | ≥ 60% |
| Scans per week | All scans, pilot area, steady state | ≥ 30 |
| Scan → meet rate | Scans ending in a profile view (`high` or confirmed `mid`) | ≥ 40% of scans of registered dogs |
| Returning scanners | Users with scans in ≥ 2 different weeks | ≥ 10 |

### System health

| Metric | Definition | Target |
|---|---|---|
| Monthly running cost | Firebase + Cloud Run, pilot load | ≤ $15 ([Costs](../06-operations/costs.md)) |
| Crash-free scans | Scan flows without app crash | ≥ 99% |

## Non-goals of V1

Growth, revenue, retention at scale, and AI benchmark performance are explicitly not goals. A pilot that *fails the validation questions cleanly* is a successful V1 — it will have answered what we built it to ask.

## Review cadence

Metrics reviewed at every milestone review and weekly during the pilot ([Session Workflow §4](../00-meta/session-workflow.md#4-weekly-review-15-minutes-first-session-of-the-week)); targets may be revised only via the [Decision Log](../07-tracking/decision-log.md) with reasoning.
