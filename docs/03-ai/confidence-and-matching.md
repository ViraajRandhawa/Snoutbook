# Confidence & Matching Policy

> **Purpose:** Defines exactly how ranked candidates become a user-facing verdict: the soft-signal re-ranking formula, the band policy, and the calibration procedure.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Identification Pipeline](identification-pipeline.md) · [ADR-0010](../02-architecture/decisions/ADR-0010-confidence-bands.md) · [ADR-0008](../02-architecture/decisions/ADR-0008-soft-candidate-filtering.md)

This policy lives in the AI service ([ADR-0010](../02-architecture/decisions/ADR-0010-confidence-bands.md): the app renders bands, never derives them). All constants are **service configuration** (env/config file), changeable without code changes; every change gets a decision-log line.

## Soft-signal re-ranking

For each neighbor photo `p` (of dog `d`) with raw cosine `s`:

```
adjusted(p) = s + w_breed · breedAgreement(scan, d) + w_geo · geoProximity(scan, d)

breedAgreement ∈ [0,1]: overlap between scan's top-3 breed labels and d's stored
                        top-3 (weighted by confidences); 0 when either side absent
geoProximity  ∈ [0,1]:  1.0 same geohash-5 cell, 0.5 neighboring cell, 0 otherwise
                        or absent
```

**Bounds (normative):** `w_breed + w_geo ≤ 0.10` — soft signals may nudge a ranking, never manufacture or destroy a match; a candidate 0.10 of cosine behind cannot be promoted past a clearly better visual match. **Initial values: `w_breed = 0, w_geo = 0`** (pure embedding — the honest baseline) until M3 calibration proves each weight earns its keep on field data.

Then per-dog aggregation: `score(d) = max(adjusted(p))` over d's photos ([pipeline stage 4](identification-pipeline.md#stage-4--re-rank--aggregate)).

## Band policy

Let `s1 = score(best dog)`, `s2 = score(second dog)` (0 if none), `margin = s1 − s2`:

| Band | Condition (initial values — placeholders until M3) | UX ([S-06](../01-product/screens.md#s-06--scan-result)) |
|---|---|---|
| `high` | `s1 ≥ 0.80` **and** `margin ≥ 0.05` | "Meet Bruno." + escape hatch |
| `mid` | `s1 ≥ 0.60`, or high-score-without-margin | "Is it one of these?" (≤ 3 candidates) |
| `low` | otherwise (incl. empty index) | "Nobody knows this dog yet" → register |

Design intent behind the shape:

- **The margin rule is the anti-twin clause:** two near-identical Indies both scoring 0.85 must produce a *question*, not a coin-flip assertion. This is Principle 2 ([safety](../01-product/product-principles.md#2-safety-before-delight)) expressed as an inequality.
- **Asymmetric error costs:** a false `high` (wrong dog asserted) is the worst outcome (wrong temperament info → unsafe interaction, risk R-001); a true match landing in `mid` costs one confirmation tap. Thresholds are therefore tuned conservative-high.
- `mid` confirmations are recorded (`uncertain_confirmed`, [Data Model → scans](../02-architecture/data-model.md#scansscanid)) — every user answer becomes labeled calibration data.

## Calibration procedure (M3 task, repeat after any embedder change)

1. **Data:** M2 bake-off set + accumulated scan records with known outcomes.
2. Plot same-dog vs. different-dog score distributions for the active `embeddingModelId`.
3. Set `high` threshold at (approximately) the point where false-high ≤ 2% on held-out pairs ([Goals](../01-product/goals-and-metrics.md#identification-quality-the-make-or-break-numbers)); set `low`/`mid` boundary to keep true matches out of `low` (a match shown as "unknown" creates duplicate registrations — the quiet failure).
4. Evaluate `w_breed`, `w_geo` one at a time against the pure baseline; adopt only if top-1 improves without raising false-high.
5. Record: config values + evaluation numbers + date in the decision log; thresholds table above updated to match reality.

**Threshold changes are config + decision-log lines, not ADRs** — the *policy shape* (three bands, margin rule, server ownership, bounds on soft weights) is the ADR-protected part.

## Duplicate-registration guard

Registration's first-photo check ([Flow B](../01-product/user-flows.md#flow-b--register-a-dog-deliberate)) reuses this exact policy: `high` or `mid` results surface "Is this already Bruno?" before a duplicate identity is created. Same pipeline, same thresholds — no special case.
