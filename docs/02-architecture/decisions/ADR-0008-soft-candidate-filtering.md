# ADR-0008: Breed and coarse location are soft ranking signals, never hard filters

> **Purpose:** Records the decision that candidate search runs over the full index, with breed and location re-ranking results rather than excluding candidates.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [Confidence & Matching](../../03-ai/confidence-and-matching.md) · [Breed Classification](../../03-ai/breed-classification.md) · [ADR-0010](ADR-0010-confidence-bands.md)

## Decision

`/v1/analyze` searches embeddings across **all** indexed dogs. Breed-estimate agreement and coarse-location proximity then adjust candidate scores as bounded bonuses/penalties ([formula](../../03-ai/confidence-and-matching.md#soft-signal-re-ranking)). No candidate is ever excluded by breed or location.

## Context

The original pipeline sketch was "search only candidates within the predicted breed(s)" — a sensible cost optimization *in a purebred world*. PawID's world is Indian streets: the dominant "breed" is Indie/mixed, classifiers are least reliable exactly there (trained on Western purebred datasets — [Breed Classification](../../03-ai/breed-classification.md)), and a hard breed filter would route the most common scans through the least trustworthy model. Meanwhile the index is tiny ([ADR-0007](ADR-0007-faiss-firestore-canonical.md)), so filtering saves nothing.

## Alternatives considered

### Option A — Full search + soft re-ranking (chosen)

- **Pros:** A breed misclassification can *demote* the right dog but never *disappear* it; location helps split visual near-twins across neighborhoods; degrades gracefully when either signal is absent; trivially tunable (weights in config).
- **Cons:** Slightly more compute (irrelevant: brute-force over thousands); two weights to calibrate at M3.

### Option B — Hard breed-filtered search (original sketch) (rejected)

- **Pros:** Smaller search space; conceptually tidy.
- **Cons:** Classifier error becomes identification error — a Lab-mix labeled "indie" on registration and "labrador" on scan is unfindable; worst for Indies, i.e. for the core user; saves compute we don't spend anyway.

### Option C — Embedding-only, no auxiliary signals (rejected, kept as fallback)

- **Pros:** Simplest possible; no calibration.
- **Cons:** Wastes genuinely discriminative information — visually similar Indies are often *geographically* distinct (territorial animals); we'd relearn this at M3 and retrofit it under pressure. (Weights set to zero reproduce this option — it remains our calibration baseline.)

## Trade-offs accepted

Two hyperparameters to tune with field data; documented risk that badly-tuned weights could demote true matches (calibration task in M3, weights start near zero).

## Reasoning

Identity is a computer-vision problem ([pipeline](../../03-ai/identification-pipeline.md)); auxiliary signals may assist the ranking but must never overrule the eyes. This inverts the original sketch *because of the India decision* — the design followed the user population.

## Consequences & long-term implications

Registration captures optional coarse location (geohash-5) as a dog field ([Data Model](../data-model.md#dogsdogid)); scanners may send theirs, used transiently ([API Spec](../api-spec.md#post-v1analyze), [Security §privacy](../security.md#privacy-commitments)); re-rank weights live in service config and are calibrated against the M2/M3 field set.

## Reversibility

**Easily reversible** (weights → 0 is Option C; a filter could be added in an afternoon if scale ever demanded it). Trigger to revisit: index > ~100k vectors makes pre-filtering a real optimization.
