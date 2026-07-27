# ADR-0020: A scan always surfaces the closest dog; `low` hedges instead of dead-ending

> **Purpose:** Records the decision that `low`-band scans carry their best candidate (with its score) instead of returning nothing — revisiting the "Option B" that [ADR-0010](ADR-0010-confidence-bands.md) rejected, and narrowing it to the part that is safe.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [ADR-0010](ADR-0010-confidence-bands.md) (amended, not superseded) · [ADR-0019](ADR-0019-background-normalized-banding.md) (decides *which* band; this one decides what a band carries) · [Confidence & Matching](../../03-ai/confidence-and-matching.md) · [Screens S-06](../../01-product/screens.md#s-06--scan-result)

## Decision

`POST /v1/analyze` returns its ranked candidates on **every** band, including `low`. Candidates are empty only when there genuinely are none — an empty gallery or no neighbors.

The band vocabulary, thresholds, margin rule, and server ownership from [ADR-0010](ADR-0010-confidence-bands.md) are **unchanged**, as is [ADR-0019](ADR-0019-background-normalized-banding.md)'s logic for choosing between them. Those two decide *which* band a scan lands in; this one decides only what a band is allowed to carry, and how the app speaks it:

| Band | Service payload | App |
|---|---|---|
| `high` | ≤ 3 candidates | "Meet Bruno." — an assertion |
| `mid` | ≤ 3 candidates | "Is it one of these?" — a question |
| `low` | ≤ 3 candidates *(new)* | "Closest we know" + `N% similar` + "we may not know this dog yet" + register CTA — a shrug |

The app never renders a `low` candidate as an identification: the copy at that band leads with its own uncertainty, and the register CTA sits directly under the card. "No match found" is gone from the product; the only remaining no-dog state is the empty gallery ("No dogs to compare with yet").

## Context

ADR-0010 rejected **Option B — "show best match whenever any candidate exists, with a confidence percentage"** on two grounds: percentages invite false confidence, and it leaves no designed path for genuine ambiguity.

Both objections were aimed at Option B as a *replacement* for bands — a single ranked list with a number attached, no policy. They do not land against keeping the band system and enriching what its weakest band carries:

- **The ambiguity path still exists.** `mid` is untouched; the margin rule still converts near-ties into questions.
- **The false-confidence risk is a copy problem at `low`, not a scoring one.** A percentage is misleading when it is presented *as a verdict*. Presented as "closest we know, and it's a weak likeness", the same number is the most honest thing on the screen — it is exactly what the service computed.

Against that, the dead end has a real cost that only became visible with the loop working end-to-end on a real device (2026-07-25): the scan is the product's reason to exist, and "No match found" ends it on nothing. The user cannot tell a dog we have never met from a dog we know but photographed badly — the two most common cases early in `field-v1`, and the ones where a visible near-miss is most diagnostic. The service had already computed the answer and was throwing it away at the last step.

## Alternatives considered

### Option A — `low` carries candidates; band policy unchanged (chosen)

- **Pros:** Every scan ends on a dog; the near-miss is visible to both user and developer (invaluable while thresholds are uncalibrated, [TD-003](../../07-tracking/tech-debt.md)); no threshold moves, so the false-`high` rate is provably untouched; reversible by one line in `build_match`.
- **Cons:** A weak candidate is now shown at all, so the copy is load-bearing — bad wording here would manufacture exactly the false confidence ADR-0010 feared.

### Option B — Lower `band_high` / `band_mid` so more scans reach `mid`

- **Pros:** No contract change at all.
- **Cons:** Directly raises the false-`high`/false-`mid` rate — trading the *safety* property for the *experience* one. This is the change ADR-0010 was actually written to prevent, and thresholds are uncalibrated placeholders, so it would be guessing with the one number that matters.

### Option C — Add a fourth band (`weak`) to the service contract

- **Pros:** Most explicit; the app switches on band alone.
- **Cons:** "Exactly three bands" is ADR-0010's protected shape, and a fourth band buys nothing the existing `low` + non-empty-candidates pair does not already express.

## Trade-offs accepted

The `low` card is the product's new sharpest edge: a user who reads only the dog's name and ignores the hedging will believe a wrong dog was identified. We accept that risk because the alternative — hiding information we computed — makes the scan useless in the exact cases that dominate a young gallery, and because the mitigation (copy, `% similar` not `% match`, register CTA under the card) sits on the screen rather than in a threshold.

**The 2026-07-26 measurements say plainly how often that card will be wrong.** On a 100-dog impostor gallery, a scan of a dog that is *not registered at all* produced a top score with a median of 0.611 and a maximum of 0.800 ([ADR-0019](ADR-0019-background-normalized-banding.md) § Context). So the closest dog shown at `low` is frequently a stranger who merely looks similar — and a score in the 50s or 60s is normal for a dog we have genuinely never seen. This is an argument *for* showing it with a number attached rather than against: "61% similar" next to "we may not know this dog yet" is a fair description of that state, whereas silence implies a certainty the service does not have. It is also why the percentage is labelled **similar** and never **match**, and why the hedge is not optional copy.

This also means **`low` results must never be treated as identifications downstream** — not for temperament display, not for the duplicate-registration guard (which continues to act on `high`/`mid` only), not in any future auto-linking.

## Reasoning

ADR-0010's real principle is *never bluff*, and it is preserved exactly: the system still asserts only when confident and unambiguous. But refusing to show what we computed is its own small dishonesty — it tells the user "nothing" when the truth is "probably nobody, and here is the nearest thing we have, which is not very near." Showing a 31% likeness labelled as a 31% likeness is the humble-machine principle applied one band further down, not a retreat from it.

## Consequences & long-term implications

- `docs/02-architecture/api-spec.md`'s "`low` band ⇒ empty or omitted candidates" is retired; the response shape is otherwise unchanged, so old app builds keep working (they ignore candidates on `low`).
- The app gains a `weak` scan outcome; `scans.outcome` gains `weak_shown` for when scan records land (F-011/T7). Whether users act on `low` cards becomes measurable calibration data of its own.
- Band copy per band is still the fixed UX contract ([Screens S-06](../../01-product/screens.md#s-06--scan-result)) — the `low` wording is now part of the safety argument and changing it is a decision, not a tweak.

## Reversibility

**Easily reversible.** One line in `ranking.build_match` restores the old payload; the app's `noMatch` path never left. The durable part is the principle — *the service does not hide what it computed; the band decides how loudly the app may speak about it*.
