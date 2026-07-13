# M3: Scan & Identify

> **Purpose:** Defines milestone M3 — the end-to-end scan loop on real phones: the "Meet Bruno" moment.
> **Class:** Living · **Status:** Planned
> **Up:** [Roadmap](../roadmap.md) · **Related:** [M2](M2-ai-core.md) · [M4](M4-knowledge-and-history.md) · [Flow C](../../01-product/user-flows.md#flow-c--scan-a-dog-the-core-loop)

## Goal

Compose M1's registration and M2's pipeline into the product: point a phone at a dog, get the honest verdict — *meet them*, *is it one of these?*, or *give them a name*. Exit is a physical two-phone demo on a real street dog. M3 is deliberately the thinnest milestone: one flow, built on proven parts — integration, calibration, and emotional register, not new machinery.

## Implementation phases

1. **Phase 1 — The loop:** [F-011](../features/F-011-scan-and-identify.md) (scan camera → analyze → band UX → profile / register handoff)
2. **Phase 2 — Calibration:** thresholds + soft weights set from field data (milestone-level work below)
3. **Phase 3 — Closing the circle:** duplicate-guard in registration goes live (F-011 task, wiring M1's inert hook)

## Features

| ID | Feature | Priority | Status |
|---|---|---|---|
| [F-011](../features/F-011-scan-and-identify.md) | Scan & identify end-to-end | P1 | Planned |

## Milestone-level work

- [ ] **Threshold calibration** per the [procedure](../../03-ai/confidence-and-matching.md#calibration-procedure-m3-task-repeat-after-any-embedder-change): band cuts + margin from `field-v1` distributions; `w_breed`/`w_geo` evaluated against the zero baseline; config + numbers decision-logged
- [ ] **Field protocol executed** ([Testing Strategy § manual field protocol](../../04-engineering/testing-strategy.md#manual-field-protocol-m3-the-meet-bruno-gate)): same-day + different-day scans, unregistered lookalike, poor light — outcomes logged
- [ ] Scan-latency budget audit: capture → verdict p50 ≤ 10 s warm, measured on mid-range Android over mobile data

## Exit criteria

- [ ] **The demo:** register a street dog on phone A; phone B (different account) scans the same dog and lands on its profile — different day, real street conditions
- [ ] An unregistered lookalike dog yields `mid` or `low` — **never a false `high`** — in the field tests
- [ ] `low` band flows into registration with the scan photo pre-filled; completing it creates the dog (Flow C → B handoff)
- [ ] All four S-06 result states + `WARMING_UP` experience implemented per [Screens](../../01-product/screens.md#s-06--scan-result); every scan writes its [scan record](../../02-architecture/data-model.md#scansscanid)
- [ ] Calibration numbers + field-protocol outcomes recorded; devlog + dashboard current; tag `v0.3.0`

## Risks specific to this milestone

False-`high` on lookalikes surviving calibration (R-001 — the margin rule + conservative cuts exist for this; field protocol is the gate) · latency budget bust on mobile data (upload dominates: [ADR-0014](../../02-architecture/decisions/ADR-0014-client-side-image-compression.md) sizes may need tightening) · cold-start UX souring the demo (min-instances=1 during field windows, [ADR-0013](../../02-architecture/decisions/ADR-0013-cloud-run-hosting.md)).

## Out of scope for this milestone

Breed info display & interaction advice (M4 — profile shows the estimate line only) · scan history list (M4; records are already written) · any threshold *automation* ([AI Roadmap H1](../../03-ai/ai-roadmap.md#horizon-1--planned-next-post-v1-triggers-defined)).
