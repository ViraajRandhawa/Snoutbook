# ADR-0014: All images are resized, compressed, and EXIF-stripped on-device before upload

> **Purpose:** Records the image-handling policy: the client normalizes every photo before it leaves the phone.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [Frontend](../frontend.md) · [Security](../security.md#privacy-commitments) · [Costs](../../06-operations/costs.md)

## Decision

Before any upload (registration photos, nose prints, scan captures), the app: resizes to **longest edge 1280 px**, encodes **JPEG quality ~80**, and **strips all EXIF metadata including GPS**. Target ≤ ~500 KB typical, 4 MB hard cap enforced by Storage rules and the API. Nose prints use the same encode at the captured crop (detail lives in resolution, and 1280 px preserves a macro crop's usable detail).

## Context

Phone cameras produce 3–12 MB HEIC/JPEGs with embedded GPS. Every megabyte uploaded costs: user data plans (pilot users on Indian mobile data), scan latency (upload dominates the ≤ 10 s budget), storage cost, and — for GPS EXIF — a privacy leak that would silently attach fine coordinates to "coarse-location-only" dog profiles ([ADR-0012](ADR-0012-public-read-dog-profiles.md)).

## Alternatives considered

### Option A — Client-side normalization (chosen)

- **Pros:** Privacy enforced *before* data leaves the device (EXIF never reaches any server); 5–20× smaller uploads directly attack scan latency and data cost; storage costs stay in free tier longer; one policy for all three photo types.
- **Cons:** Discards resolution potentially useful to future models (accepted: 1280 px comfortably exceeds every V1 model's input size — detector/embedder inputs are ≤ ~518 px); client bug = bad data at the source (mitigated: server validates size/type as backstop).

### Option B — Upload originals, normalize server-side (rejected)

- **Pros:** Maximum-fidelity archive for future training.
- **Cons:** GPS EXIF lands on infrastructure even if stripped later — the privacy promise becomes "we delete it," not "we never had it"; uploads 5–20× slower on mobile data (scan UX dies); server image processing = more Cloud Run time.

### Option C — Adaptive quality (network-aware sizes) (rejected for V1)

- **Pros:** Optimal per conditions.
- **Cons:** Tuning surface and test matrix for marginal gain over a well-chosen constant; can be added inside the same policy later without contract changes.

## Trade-offs accepted

We permanently forgo full-resolution originals. If future models want more than 1280 px (plausible for nose-print ridges), the constant is one config change *forward* — existing archives stay at capture-time resolution. Nose-print detail sufficiency is explicitly part of the M2 quality review ([ADR-0009](ADR-0009-nose-print-capture-now.md)).

## Reasoning

The privacy argument alone decides this (never-collected beats collected-then-deleted); latency and user data cost independently point the same way.

## Consequences & long-term implications

Implemented once in the app's image pipeline ([Frontend § Camera & images](../frontend.md#camera--images)); constants live in app config; Storage rules encode the 4 MB backstop; the M2 nose review may raise the nose-print edge to e.g. 2048 px — that change is a decision-log line, not a new ADR.

## Reversibility

**Easily reversible going forward** (constants), **irreversible backward** (originals were never kept) — which is exactly the accepted trade.
