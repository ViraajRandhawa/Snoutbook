# ADR-0013: The AI service runs on Cloud Run (CPU, scale-to-zero)

> **Purpose:** Records the hosting decision for the AI service and the cold-start trade it accepts.
> **Class:** Permanent · **Status:** Accepted (explicitly reversible)
> **Up:** [ADR Index](README.md) · **Related:** [Deployment](../../06-operations/deployment.md) · [Costs](../../06-operations/costs.md) · [ADR-0007](ADR-0007-faiss-firestore-canonical.md)

## Decision

The AI service ships as a container to **Cloud Run**, region `asia-south1` (Mumbai, colocated with Firebase): CPU-only, 2 vCPU / 4 GiB, concurrency ~4, `min-instances = 0` by default (raised to 1 manually during demos/pilot bursts). Model weights are baked into the image at build time.

## Context

The service is bursty (a pilot neighborhood scans dozens of times a day, not per second), stateless by design ([ADR-0007](ADR-0007-faiss-firestore-canonical.md) made the index rebuildable), and budget-capped (≤ $15/mo, [Costs](../../06-operations/costs.md)). Models chosen for V1 are small enough for CPU inference in low seconds ([Model Registry](../../03-ai/model-registry.md)).

## Alternatives considered

### Option A — Cloud Run, scale-to-zero (chosen)

- **Pros:** ~$0 when idle — fits the budget by construction; zero server ops (patching, restarts); same GCP project/IAM as Firebase (ambient service account, no key management); deploys are `gcloud run deploy`; scales past the pilot without redesign.
- **Cons:** Cold starts: container pull + torch import + model load + index rebuild ≈ 10–30 s — first scan of a quiet hour is slow (mitigated by the `WARMING_UP` UX, [API Spec](../api-spec.md#error-envelope-all-non-2xx), and `min-instances=1` during known-active periods); 4 GiB ceiling constrains model choice (a feature, honestly).

### Option B — Small always-on VM (e.g. e2-small + swap) (rejected, documented fallback)

- **Pros:** No cold starts; FAISS could live forever in memory; predictable ~$15–25/mo.
- **Cons:** We become sysadmins (updates, disk, restarts, monitoring); burns the entire budget as a floor; state-on-a-box invites the sync bugs ADR-0007 eliminated. **This is the documented fallback** if cold-start pain exceeds the mitigation.

### Option C — Serverless GPU platforms (Modal / Replicate / HF Inference) (rejected for V1)

- **Pros:** GPU on tap; nice ML ergonomics; would matter if models were heavy.
- **Cons:** Another vendor + secret + billing relationship outside GCP; per-call pricing hostile to a free pilot; V1 models don't need GPU.

## Trade-offs accepted

Cold-start latency on the first request after idle — accepted, made honest in UX, and bounded by keeping models small and rebuilds fast (measured at M2; budget: ≤ 30 s cold, ≤ 10 s warm p50 scan).

## Reasoning

Every property of the service was already shaped for serverless (stateless, rebuildable, small models); Cloud Run is the shortest line between a container and a URL inside the platform we already pay attention to. The fallback (Option B) is one `docker run` away precisely because the container is the artifact.

## Consequences & long-term implications

Dockerfile + deploy steps live in [Deployment](../../06-operations/deployment.md); `/healthz` drives revision health checks; cold-start time becomes a tracked metric; if nose-print matching or fine-tuned models later demand GPU, hosting gets re-decided (new ADR) without touching the app (contract shield, [ADR-0005](ADR-0005-standalone-ai-service.md)).

## Reversibility

**Easily reversible** — the artifact is a standard container; VM fallback documented above. Trigger: cold-start complaints during pilot despite mitigations, or sustained traffic making always-on cheaper.
