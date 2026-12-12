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
geoProximity  ∈ [0,1]:  1.0 same geohash-5 cell, 0.5 within GEO_NEAR_KM (~one
                        cell), 0 otherwise or absent
```

**Bounds (normative):** `w_breed + w_geo ≤ 0.10` — soft signals may nudge a ranking, never manufacture or destroy a match; a candidate 0.10 of cosine behind cannot be promoted past a clearly better visual match. Pinned by a test (`test_soft_weights_stay_within_the_normative_bound`), so a config edit that breaks the bound fails the gate rather than a field test.

**Current values: `w_breed = 0.04`, `w_geo = 0.06`** — the budget is now fully spent, exactly at the bound. Geo went live 2026-07-26 with the app's location capability; breed followed on 2026-07-28, once F-009's registration flow started producing breed labels a human had actually confirmed. Breed is the second *independent* axis: two dogs that share a neighbourhood and an embedding neighbourhood can still be a Labrador and an Indie, and nothing else in the pipeline says so. It is the smaller of the two weights on purpose, because breed estimates are weakest on exactly the dogs this product exists for ([the Indie problem](breed-classification.md#the-indie-problem)).

`breedAgreement`'s stored side prefers a **registrant-confirmed** `breedLabel` (carried at confidence 1.0) over the AI's `breedEstimate` — the registrant was standing in front of the dog and the classifier was not. That certainty cannot inflate the signal, because agreement takes the `min` of the two sides: an unsure *scan* still yields an unsure contribution. `w_breed` is **reasoned rather than measured** ([TD-BREED-WEIGHT](../07-tracking/tech-debt.md)) and is safe to ship only because of the bound below — `test_no_soft_signal_combination_can_manufacture_a_high_band` pins that both weights at full agreement cannot push a sub-threshold candidate into a `high` band, so the worst case is a slightly wrong ordering, never a false identification. Proximity is computed by **decoding both geohash cells and measuring the real distance between their centres**, not by comparing string prefixes — adjacent cells routinely disagree on their 4th character, so the old prefix proxy scored dogs a hundred metres apart as unrelated while calling dogs four kilometres apart neighbours.

An absent location on either side scores 0, which is *no signal* and never a penalty: most dogs on file predate location capture, and the weights are one-sided bonuses so those dogs are never pushed down for it.

### Area and breed first

[ADR-0029](../02-architecture/decisions/ADR-0029-scan-area-breed-first.md). The service builds a **prior set** for each scan: the active dogs whose home cell lies within `geo_near_km` of the scan's cell **and** whose breed is compatible. A dog is compatible when either side is unknown, Indie or mixed, or when the two top-3 label lists share a label. With one signal, that signal alone decides; with neither, there is no prior. Search adds up to `prior_top_k` photos from prior dogs to the global top-k. A prior dog at raw cosine ≥ `prior_floor` gets `+ w_prior` in `adjusted` (**`w_prior = 0.06`, `prior_floor = 0.50`**, measured on dev data 2026-11-20). Like the other bonuses, it orders and never bands, so it sits outside the 0.10 budget above. A prior dog shown ahead of a higher-raw outsider makes the margin negative, so the band can be `mid` at most. Archived dogs are never in the index or the ranking.

### Breed gate and one row per dog

[ADR-0035](../02-architecture/decisions/ADR-0035-breed-gate-show-floor.md). After ranking and before banding, a candidate is removed when the scan and the dog are both confident pure breeds (top-1 ≥ `breed_gate_min_confidence` 0.60, no `indie`/`mixed`, known labels, neither Indie/mix flag) whose top-3 overlap Σ min(p_scan, p_dog) is below `breed_gate_max_overlap` (0.25), unless its cosine is ≥ `breed_gate_cosine_override` (0.80). The dog side is the dog's own breed (owner label, else the registration mean), never the matching photo. Then a candidate with a photo at cosine ≥ `duplicate_photo_cosine` (0.97) to a better-ranked candidate's photo is dropped as the same dog registered again. Margin and separation are read on what is left. `BREED_GATE=off` disables the gate; each removal is logged.

Then per-dog aggregation: `score(d) = max(adjusted(p))` over d's photos ([pipeline stage 4](identification-pipeline.md#stage-4--re-rank--aggregate)).

## Band policy

Let `s1 = score(best dog)`, `s2 = score(second dog)` (0 if none), `margin = s1 − s2`. Since [ADR-0019](../02-architecture/decisions/ADR-0019-background-normalized-banding.md) there is also a scale-free statistic:

```
baseline   = median score of every candidate below the top one   ("the typical wrong dog")
separation = (s1 − baseline) / (1 − baseline)
```

and **which rule applies depends on whether there is a field to compare against.**

**Regime A — fewer than `BAND_MIN_IMPOSTORS` (3) competitors.** No baseline can be estimated, so the absolute thresholds decide alone. This is the young-gallery case, and it is safe *because* it is young: with one dog registered there is only one dog the service can be wrong about.

| Band | Condition | UX ([S-06](../01-product/screens.md#s-06--scan-result)) |
|---|---|---|
| `high` | `s1 ≥ 0.70` **and** `margin ≥ 0.12` | "Meet Bruno." + escape hatch |
| `mid` | `s1 ≥ 0.55` | "Is it one of these?" (≤ 3 candidates) |
| `low` | otherwise (incl. empty index) | "Closest we know" + `N% similar` + "we may not know this dog yet" → register |

**Regime B — a real field.** Absolute similarity alone stops being evidence, because with enough dogs on file somebody always looks similar. `high` must clear all three bars:

| Band | Condition |
|---|---|
| `high` | `s1 ≥ 0.70` **and** `separation ≥ 0.55` **and** `margin ≥ 0.12` |
| `mid` | `s1 ≥ 0.55`, **or** (`separation ≥ 0.35` **and** `s1 ≥ 0.50` — the `BAND_FLOOR` interlock) |
| `low` | otherwise |

The bar therefore tightens by itself as the gallery grows, which no fixed number could do. Every scan logs `separation` (`null` marks Regime A), so a band is always explicable after the fact.

**What a band decides, and what it does not.** The rules above choose the band; they never decide whether a dog is shown. **Every band returns its ≤ 3 candidates at cosine ≥ `show_floor` (0.55), `low` included** ([ADR-0020](../02-architecture/decisions/ADR-0020-scan-always-surfaces-closest-dog.md), floor from [ADR-0035](../02-architecture/decisions/ADR-0035-breed-gate-show-floor.md)) — the band governs the register the app speaks in (assert / ask / hedge), so a `low` result renders as "Closest we know · `N% similar`" beside an invitation to register. Empty candidates mean an empty index, no neighbours, or none over the floor: the app's "No match". `low` results are shown but are **never identifications**: they must not drive temperament display, the duplicate-registration guard, or any auto-linking. The overlap documented immediately below is exactly why that copy hedges as hard as it does.

**Where these numbers came from (2026-07-26).** The previous `0.80 / 0.60 / margin 0.05` had never been measured against anything; they were set at Dev-OS inception as explicit placeholders. Measured on real photos of a real registered dog ([`spot-v0`](model-registry.md#evaluation-sets)), two photos of one dog in different poses score **0.66–0.76** — so the 0.80 bar was unreachable by any genuine cross-photo match, and only a scan of the *identical registered image* ever cleared it ([BUG-008](../07-tracking/bugs.md)). `margin_min` rose from 0.05 to 0.12 because measured wrong answers had a *median* margin of 0.036 — a 0.05 gap sat inside the noise of being confidently wrong.

**What the numbers do not claim.** On that same data, once the correct dog was absent from the gallery, no threshold combination reached the ≤ 2% false-high goal while catching more than a third of true matches; the true-match and wrong-answer distributions genuinely overlap. The thresholds above are set for the *small-gallery* regime the project is actually in, where the measured false-high rate is ~0.5%. They are honest placeholders calibrated on one dog — better than unmeasured guesses, and still not [`field-v1`](model-registry.md#evaluation-sets).

Design intent behind the shape:

- **The margin rule is the anti-twin clause:** two near-identical Indies both scoring 0.85 must produce a *question*, not a coin-flip assertion. This is Principle 2 ([safety](../01-product/product-principles.md#2-safety-before-delight)) expressed as an inequality.
- **Asymmetric error costs:** a false `high` (wrong dog asserted) is the worst outcome (wrong temperament info → unsafe interaction, risk R-001); a true match landing in `mid` costs one confirmation tap. Thresholds are therefore tuned conservative-high.
- `mid` confirmations are recorded (`uncertain_confirmed`, [Data Model → scans](../02-architecture/data-model.md#scansscanid)) — every user answer becomes labeled calibration data.

## Calibration procedure (M3 task, repeat after any embedder change)

1. **Data:** M2 bake-off set + accumulated scan records with known outcomes. `scripts/embedder_bakeoff.py` is the harness — it runs the real stages and the real band policy over any `<dogId>/photos` directory and reports every statistic below, including `separation`.
2. Plot same-dog vs. different-dog score distributions for the active `embeddingModelId`. Plot `separation` for true matches against `separation` for scans whose correct dog was deliberately withheld — that second distribution is the false-high risk, and it is the one that decides `BAND_HIGH_SEP`.
3. Set `high` threshold at (approximately) the point where false-high ≤ 2% on held-out pairs ([Goals](../01-product/goals-and-metrics.md#identification-quality-the-make-or-break-numbers)); set `low`/`mid` boundary to keep true matches out of `low` (a match shown as "unknown" creates duplicate registrations — the quiet failure).
4. Evaluate `w_breed`, `w_geo` one at a time against the pure baseline; adopt only if top-1 improves without raising false-high.
5. Record: config values + evaluation numbers + date in the decision log; thresholds table above updated to match reality.

**Threshold changes are config + decision-log lines, not ADRs** — the *policy shape* (three bands, margin rule, server ownership, bounds on soft weights) is the ADR-protected part.

## Duplicate-registration guard

Registration's first-photo check ([Flow B](../01-product/user-flows.md#flow-b--register-a-dog-deliberate)) reuses this exact policy: `high` or `mid` results surface "Is this already Bruno?" before a duplicate identity is created. Same pipeline, same thresholds — no special case. `low` candidates, now that they are returned ([ADR-0020](../02-architecture/decisions/ADR-0020-scan-always-surfaces-closest-dog.md)), are **not** surfaced here: interrupting a registration over a weak likeness would train users to dismiss the prompt that exists to catch real duplicates.
