# ADR-0009: Nose prints — capture and store from day one, match later

> **Purpose:** Records the decision to make nose-print capture part of V1 registration while explicitly excluding nose-print matching from the V1 pipeline.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [Scope V1](../../01-product/scope-v1.md) · [AI Roadmap](../../03-ai/ai-roadmap.md) · [Identification Pipeline](../../03-ai/identification-pipeline.md)

## Decision

Registration includes a guided nose-print capture step (1–3 macro shots, skippable with warning — [S-07b](../../01-product/screens.md#s-07--registration-wizard-three-steps-one-route)). Nose photos are stored as `type: nose` photo documents. The V1 identification pipeline **does not use them**; matching runs on body/face embeddings only.

## Context

Dog nose patterns (rhinarium ridges) are individually unique and stable from ~6 months of age — research and commercial systems (e.g. insurance-industry pet ID) support this. But published systems assume controlled, sharp, well-lit macro captures. Whether *strangers photographing free-roaming street dogs* can produce matchable nose images is completely unvalidated — the dog must be calm, close, and still. Meanwhile body/face embeddings work on exactly the photos users will actually manage to take.

## Alternatives considered

### Option A — Capture now, match later (chosen)

- **Pros:** Builds the biometric archive from the first registered dog (data we can never retroactively collect); validates *capturability* in the field at near-zero engineering cost; keeps the V1 pipeline on proven ground; delivers the product promise ("capture a nose print") honestly.
- **Cons:** Adds a registration step (mitigated: skippable); stores data with no immediate function — must be honest about that in product copy.

### Option B — Nose-print matching as a V1 identification signal (rejected)

- **Pros:** Potentially the strongest identity signal available; differentiating.
- **Cons:** No off-the-shelf street-condition model exists; would need dataset + training ([ADR-0006](ADR-0006-pretrained-models-only.md) forbids that for V1); risks coupling V1's success to the project's most speculative component.

### Option C — Drop nose prints entirely from V1 (rejected)

- **Pros:** Shortest registration flow.
- **Cons:** Forfeits the archive — when nose matching becomes feasible, we'd start from zero; loses the field data (VQ4 in [Goals](../../01-product/goals-and-metrics.md)) on whether capture is even viable; abandons a core product idea without evidence.

## Trade-offs accepted

Registration friction (+~20 s) and storage of currently-unused biometrics, disclosed in flow copy ("helps identify dogs even better in the future").

## Reasoning

The nose print is a *call option*: cheap to buy now (one capture screen), impossible to buy later (dogs already registered won't be recaptured at scale). Meanwhile the skip-rate and image-quality data directly answer validation question VQ4.

## Consequences & long-term implications

`nosePrintStatus` on dogs drives re-capture nudges; M2 includes a manual quality review of collected nose images; nose-print matching research (segmentation, ridge descriptors vs. learned embeddings) is a defined [AI Roadmap](../../03-ai/ai-roadmap.md) track with its own future ADR when activated.

## Reversibility

**Easily reversible** (remove one wizard step; archived images keep their value). The *matching* decision is deferred, not made.
