# ADR-0019: Confidence bands read the top score against the field, not against a fixed number

> **Purpose:** Records the decision to add a background-normalized route to the band policy, so a verdict depends on how far the best candidate stands above the other candidates rather than only on an absolute cosine threshold.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [ADR-0010](ADR-0010-confidence-bands.md) (extended, not superseded) · [Confidence & Matching](../../03-ai/confidence-and-matching.md) · [ADR-0008](ADR-0008-soft-candidate-filtering.md)

## Decision

The band policy gains a second, **scale-free** route to a verdict. Alongside the absolute thresholds, the service computes

```
baseline   = median score of every candidate below the top one   (the "typical wrong dog")
separation = (s1 − baseline) / (1 − baseline)
```

and decides by regime:

- **Fewer than `BAND_MIN_IMPOSTORS` competitors** — there is no field to characterise, so the absolute thresholds decide alone, exactly as before.
- **Otherwise** — `high` additionally requires `separation ≥ BAND_HIGH_SEP`, and `mid` may also be reached by separation alone provided the top score clears an absolute floor (`BAND_FLOOR`).

[ADR-0010](ADR-0010-confidence-bands.md) is **extended, not overturned**: three bands, the margin rule, service-side ownership, and the bounds on soft-signal weights all stand unchanged.

## Context

The absolute thresholds (`high ≥ 0.80`, `mid ≥ 0.60`) were set on 2026-07-13, before any embedder existed, and were explicitly logged as placeholders. Nothing measured them until 2026-07-26, when a real registered dog's three photos went through the real pipeline: **two photos of the same dog in different poses score 0.66–0.76**, so *every* true cross-photo match sat below the `high` bar. The only thing that ever cleared 0.80 was scanning the identical image that had been registered — which is precisely the symptom the field test reported ([BUG-008](../../07-tracking/bugs.md)).

Recalibrating the numbers fixes today. It does not fix the underlying fragility, which is that **a cosine threshold is a statement about one specific embedder's output distribution**, and the project intends to swap embedders as soon as `field-v1` exists ([Q-003](../../07-tracking/open-questions.md)). A number that must be re-derived from scratch on every model change, and that silently means something different if anyone forgets, is a poor place to encode a safety policy.

There is a second, sharper problem that no fixed number can solve. Measured on a 100-dog impostor gallery, the top score for a scan of a dog that **is not registered at all** had a median of 0.611 and a maximum of 0.800 — overlapping the true-match range almost completely. Absolute similarity stops being evidence as the gallery grows, because with enough dogs on file somebody always looks similar. What distinguishes a real match is not that the score is high, but that it is high *relative to what this same photo scored against everyone else*.

## Alternatives considered

### Option A — Add a background-normalized route, regime-switched on gallery size (chosen)

- **Pros:** The bar tightens automatically as the gallery grows, which is the direction the risk moves. Survives an embedder swap, because a ratio of two cosines from the same scan is unchanged by a shift in the embedder's scale. Degrades honestly on a young gallery by falling back to the absolute route instead of pretending to know something it can't. Both routes remain plain config.
- **Cons:** Two regimes to reason about and two more constants to calibrate; the impostor median is a noisy estimator on small galleries (mitigated by the minimum-competitors abstention).

### Option B — Just recalibrate the absolute thresholds (rejected)

- **Pros:** No new concepts; one config line.
- **Cons:** Fixes the symptom for exactly one embedder and one gallery size. Every model swap silently re-breaks it, and it has no answer at all to the growing-gallery false-match problem — the failure mode is a *confidently wrong* dog, which is the worst outcome the product can produce ([R-001](../../07-tracking/risks.md)).

### Option C — Learn a calibrated probability from scan outcomes (rejected for V1)

- **Pros:** The principled endpoint; `mid` confirmations are already recorded as labelled data for exactly this.
- **Cons:** Needs a volume of labelled scans that does not exist yet and cannot exist before this fix ships — the app has to find dogs before anyone can confirm them. Revisit at M3 with real scan history.

## Trade-offs accepted

Two additional constants (`BAND_HIGH_SEP`, `BAND_MID_SEP`) plus a floor and a minimum field size, all uncalibrated against `field-v1` and all set from a **one-dog** positive sample against a purebred impostor set — directional, not authoritative. The regime switch means the same top score can band differently depending on how many dogs are registered; that is intended behaviour, and it is logged per request (`separation: null` marks the absolute-only regime) so it is never a mystery in hindsight.

Honest limitation recorded with the decision: on the measured data **no threshold combination reached the ≤ 2% false-high goal while catching more than a third of true matches** once the correct dog was absent from the gallery. The distributions genuinely overlap. This ADR makes the policy adaptive and inspectable; it does not claim to have solved separability, which remains [R-004](../../07-tracking/risks.md) and is what the `field-v1` bake-off exists to answer.

## Reasoning

A confidence band is a claim about evidence, and evidence is comparative. "This dog scored 0.75" means nothing on its own; "this dog scored 0.75 while every other dog scored around 0.30" means a great deal, and "…while four other dogs scored 0.72" means something else entirely. Encoding that comparison in the policy is not extra machinery — it is what the policy was always trying to approximate with a constant.

## Consequences & long-term implications

Band constants stay service config and stay changeable without a deploy ([ADR-0010](ADR-0010-confidence-bands.md)). The calibration procedure in [Confidence & Matching](../../03-ai/confidence-and-matching.md#calibration-procedure) gains the separation statistic as an output to plot alongside the raw distributions. `scripts/embedder_bakeoff.py` reports both, so any future embedder is evaluated on the policy that will actually judge it.

## Reversibility

**Easily reversible.** Setting `BAND_MIN_IMPOSTORS` above any realistic candidate count permanently selects the absolute-only regime, reproducing ADR-0010's original behaviour exactly. Trigger to revisit: enough labelled scan outcomes to fit Option C.
