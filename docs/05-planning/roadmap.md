# Roadmap

> **Purpose:** The single ordered sequence of milestones from empty repo to V1 release, with the current position marker.
> **Class:** Living · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Planning System](README.md) · [Goals & Metrics](../01-product/goals-and-metrics.md) · [Dashboard](../07-tracking/dashboard.md)

**Current position: ▶ M1** (M0 done 2026-07-17, tag `v0.0.1`; M1 code scope complete same day — field/device/console items remain). Live detail always in the [Dashboard](../07-tracking/dashboard.md).

## The sequence

| # | Milestone | Proves | Status | Tag on exit |
|---|---|---|---|---|
| ✅ M0 | [Foundation](milestones/M0-foundation.md) | The machine runs: both toolchains, Firebase wired, Dev OS operating | **Done** (2026-07-17) | `v0.0.1` |
| ▶ M1 | [Registration](milestones/M1-registration.md) | A dog can be given a durable identity by a stranger's phone | **Active** (code done; field work remains) | `v0.1.0` |
| M2 | [AI Core](milestones/M2-ai-core.md) | Embeddings can tell individual Indian street dogs apart (the technical bet — VQ1) | Planned | `v0.2.0` |
| M3 | [Scan & Identify](milestones/M3-scan-and-identify.md) | **The "Meet Bruno" moment** — the product's reason to exist, end-to-end on two phones | Planned | `v0.3.0` |
| M4 | [Knowledge & History](milestones/M4-knowledge-and-history.md) | Meeting a dog is *worth something*: breed info, safety advice, memory of encounters | Planned | `v0.4.0` |
| M5 | [Hardening & Beta](milestones/M5-hardening-and-beta.md) | Strangers can use it unsupervised: secure, compliant, honest failure states | Planned | `v0.5.0` → pilot → `v1.0.0` |

## Sequencing logic (why this order)

- **M1 before M2:** the AI needs registered dogs to search; registration also starts accumulating the field photos M2's bake-off evaluates on.
- **M2 is the kill-or-commit gate:** if pretrained embeddings can't separate similar Indies ([R-004](../07-tracking/risks.md)), we learn it here for the price of a bake-off — before building the scan UX on top. A bad M2 result reroutes the roadmap (fine-tuning moves up from the [AI Roadmap](../03-ai/ai-roadmap.md)); it does not kill the project silently.
- **M3 is deliberately thin:** one flow, built on proven M1+M2 parts — the integration milestone, kept small because integration risk is schedule risk.
- **M4 after M3:** knowledge content makes *meetings* richer; it's worthless until meetings happen.
- **M5 last and boring:** hardening against a stable product, with Play-policy work (account deletion) done when the feature set is final.

## Post-V1 (pointer only)

The pilot (~8 weeks, one neighborhood) measures the [success metrics](../01-product/goals-and-metrics.md#success-metrics); what happens after is decided by those numbers, drawing from [Future Ideas](../01-product/future-ideas.md) and the [AI Roadmap](../03-ai/ai-roadmap.md) — nothing post-V1 is scheduled today.
