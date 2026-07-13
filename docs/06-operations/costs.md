# Costs

> **Purpose:** The running-cost model, free-tier map, budget, and the alarms that keep a hobby-budget project from surprise bills.
> **Class:** Living · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [ADR-0013](../02-architecture/decisions/ADR-0013-cloud-run-hosting.md) · [Goals & Metrics](../01-product/goals-and-metrics.md#system-health) · [Dependency Map](../08-reference/dependency-map.md)

**Budget: ≤ $15/month through the pilot** (a [system-health metric](../01-product/goals-and-metrics.md#system-health), not an aspiration). Design already does the heavy lifting — scale-to-zero hosting, client-side compression, no per-call AI vendors; this document keeps it true. Prices/quotas below are planning-grade as of 2026-07; re-verify against current pricing pages at M5 (checklist item) — the *shape* of the model matters more than the cents.

## Where money could go

| Line | Driver | Pilot-scale estimate | Control |
|---|---|---|---|
| Cloud Run (AI service) | vCPU/GiB-seconds while serving; **min-instances** | ~$0 idle (scale-to-zero); dozens of scans/day ≈ pennies; `min-instances=1` ≈ **$10–15/mo** — the single biggest lever | Default 0; raise only for demo/pilot windows, revert after ([Deployment](deployment.md#ai-service-cloud-run)) |
| Firestore | reads/writes/storage; embeddings add ~4 KB/photo | Free tier: 50k reads + 20k writes/day, 1 GiB — pilot fits with 10× headroom | Boot rebuild reads all embeddings: fine at pilot scale, watched via rebuild logs ([ADR-0007 trigger](../02-architecture/decisions/ADR-0007-faiss-firestore-canonical.md)) |
| Cloud Storage | photos (~500 KB × 3–5/dog + scans) | 500 dogs + 2k scans ≈ **~2 GB** → cents | [ADR-0014](../02-architecture/decisions/ADR-0014-client-side-image-compression.md) compression is the control |
| Firebase Auth | free at this scale (email/Google) | $0 | — |
| Artifact Registry / Cloud Build | container images (~2 GB each) | ≲ $1/mo | prune old images quarterly (chore) |
| Egress (image serving) | profile photo views | pennies at pilot scale | revisit if a web viewer ever ships |
| One-time | Play developer account | **$25 once** (M5) | — |

**Expected steady state: $0–3/mo with min-instances=0; $12–18/mo during pilot windows with min-instances=1.** The budget is honest because the architecture was designed to make it so.

## Plan & alarms (set up during F-007 / verified at M5 checklist)

1. Firebase **Blaze** plan on both projects (required by Cloud Run integration; Spark's limits would bite anyway) — Blaze with $0 usage bills $0.
2. **GCP budget alerts:** $5 / $10 / $15 thresholds → email, on both projects.
3. **Firestore usage dashboard** glanced at weekly reviews during pilot ([Session Workflow §4](../00-meta/session-workflow.md#4-weekly-review-15-minutes-first-session-of-the-week)); any line trending to bust the budget gets a risk-register row and a design response, not a shrug.
4. Dev project is disposable — wiping dev data periodically also keeps its costs at zero.

## Cost smells (act, don't observe)

Cloud Run billed hours with min-instances=0 (something is polling the service — find it) · Firestore reads spiking without user growth (a chatty query in the app — profile it) · Storage growth without registrations (orphaned uploads — the F-003 rollback path has a leak).
