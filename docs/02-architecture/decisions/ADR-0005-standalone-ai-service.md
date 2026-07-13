# ADR-0005: A standalone Python/FastAPI AI service (not on-device, not Functions)

> **Purpose:** Records the decision to run all computer vision in a separate Python service behind a versioned HTTP API.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [API Spec](../api-spec.md) · [AI Overview](../../03-ai/overview.md) · [ADR-0013](ADR-0013-cloud-run-hosting.md)

## Decision

Detection, breed classification, embedding, and vector search run in `ai-service/` — Python + FastAPI + PyTorch + FAISS — exposed to the app only through the [API Specification](../api-spec.md).

## Context

The identification pipeline is the project's novel, fastest-evolving part: models will be swapped, thresholds recalibrated, and search strategies revised repeatedly ([AI Roadmap](../../03-ai/ai-roadmap.md)). The mobile app, by contrast, should stay boring. The pipeline also needs the PyTorch/FAISS ecosystem and centralized state (the index).

## Alternatives considered

### Option A — Standalone Python service (chosen)

- **Pros:** Full PyTorch/FAISS ecosystem; models/thresholds evolve behind a stable contract with zero app releases; one shared index is trivially consistent; server-side = evaluable (we see real inputs' metrics); Python is the CV lingua franca.
- **Cons:** Network hop (latency + connectivity requirement); a service to host, secure, and pay for; cold starts ([ADR-0013](ADR-0013-cloud-run-hosting.md)).

### Option B — On-device inference (TFLite/ONNX in the app) (rejected for V1)

- **Pros:** Offline scanning; zero inference cost; no service ops; privacy (image never leaves device).
- **Cons:** Model conversion + per-device debugging tax; every model/threshold change ships via app release — deadly for a calibration-heavy V1; the *search index* still needs a server (or full-index sync to devices); splits the pipeline across two runtimes.

### Option C — Firebase Cloud Functions (Python) (rejected)

- **Pros:** Same platform as backend, deploy simplicity.
- **Cons:** Memory/CPU ceilings and cold-start behavior are hostile to torch + resident FAISS index; container control (model weights baked into image) is exactly what Functions abstracts away.

## Trade-offs accepted

Scanning requires connectivity (accepted, [Known Limitations](../../07-tracking/known-limitations.md)); we operate one service and pay its (small) cost.

## Reasoning

V1's core risk is *identification quality*, which demands rapid model iteration and centralized evaluation. A service isolates that volatility behind a contract, keeping the app releasable on its own cadence. On-device remains the obvious future optimization once the pipeline stabilizes — the API boundary is designed so the app wouldn't know the difference.

## Consequences & long-term implications

The API spec becomes a load-bearing contract; service hosting is its own decision ([ADR-0013](ADR-0013-cloud-run-hosting.md)); index state management follows ([ADR-0007](ADR-0007-faiss-firestore-canonical.md)). Future: an on-device *pre-gate* (cheap "is there a dog?" check) can cut wasted uploads without moving the pipeline.

## Reversibility

**Reversible with effort** (moving to on-device is a big but bounded project; the contract localizes the blast radius). Trigger: pipeline stability + offline demand + device NPU ubiquity.
