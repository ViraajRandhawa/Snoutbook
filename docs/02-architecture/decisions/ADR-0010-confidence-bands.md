# ADR-0010: Three confidence bands decide the scan UX; the service owns the policy

> **Purpose:** Records the decision to map match scores to exactly three UX outcomes (high / mid / low) and to compute that mapping server-side.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [Confidence & Matching](../../03-ai/confidence-and-matching.md) · [User Flows](../../01-product/user-flows.md) · [ADR-0008](ADR-0008-soft-candidate-filtering.md)

## Decision

Every analyze response carries `band ∈ {high, mid, low}`:

- **high** → app presents the top match as the dog ("Meet Bruno"), with a "Not this dog?" escape.
- **mid** → app presents ≤ 3 candidates as a question ("Is it one of these?").
- **low** → app treats the dog as unknown and offers registration.

Band assignment (thresholds + margin rule, initial values in [Confidence & Matching](../../03-ai/confidence-and-matching.md#band-policy)) is computed **in the AI service** from re-ranked scores; the app never derives bands from raw scores.

## Context

Identification is probabilistic; the UX must not be. Users need exactly one of three honest experiences: *found it*, *help me decide*, or *it's new*. And a wrong "found it" is the product's worst failure — someone may act on the wrong dog's temperament information ([Principle 2](../../01-product/product-principles.md#2-safety-before-delight), risk R-001).

## Alternatives considered

### Option A — Three server-side bands (chosen)

- **Pros:** Uncertainty becomes a designed experience (mid band converts doubt into a human confirmation — which also yields labeled ground truth, [Data Model → scans](../data-model.md#scansscanid)); thresholds recalibrate server-side without app releases (crucial during M3 field tuning); one policy for all app versions.
- **Cons:** Bands are coarser than scores (deliberate); server policy must be documented for app copy to match (this ADR + spec do that).

### Option B — Show best match whenever any candidate exists, with a confidence percentage (rejected)

- **Pros:** Simplest logic; feels transparent.
- **Cons:** "87%" invites false confidence and misreads (percent of *what*?); no designed path for genuine ambiguity; wrong-match failures become common instead of rare-by-policy.

### Option C — Client-side thresholds (rejected)

- **Pros:** Offline-decidable, fewer response fields.
- **Cons:** Every calibration = app release + version skew (old apps applying stale thresholds silently); policy and pipeline must move together — same owner, same deploy.

## Trade-offs accepted

Some true matches will land in `mid` (asked, not asserted) — by design, we trade recall-at-high for a near-zero false-"high" rate. Initial thresholds are guesses until M3 calibration; the doc marks them as such.

## Reasoning

The band system encodes the humble-machine principle into the contract itself: the system asserts only when confident *and unambiguous* (margin rule), asks when uncertain, and never bluffs. Server ownership makes honesty tunable at the speed of data.

## Consequences & long-term implications

Scan records store band + user confirmations → a growing labeled set that makes each recalibration better-grounded; band wording in [Screens S-06](../../01-product/screens.md#s-06--scan-result) is the fixed UX contract per band; threshold changes are config + decision-log lines, not ADRs.

## Reversibility

**Easily reversible** (thresholds and even band count are config + copy). The *server-owns-policy* boundary is the durable part; moving it client-side would need its own ADR.
