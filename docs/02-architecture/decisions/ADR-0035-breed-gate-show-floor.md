# ADR-0035: A plainly different breed is never a match; weak rows are not shown; one row per dog

> **Purpose:** Records why matching stopped treating breed as only a soft signal, why `low` no longer carries a stranger, and why one dog registered twice shows once.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [ADR-0008](ADR-0008-soft-candidate-filtering.md) (its "no candidate is ever excluded by breed" is amended here) · [ADR-0029](ADR-0029-scan-area-breed-first.md) (breed compatibility, reused) · [ADR-0020](ADR-0020-scan-always-surfaces-closest-dog.md) (its "`low` carries ≤ 3 candidates" is superseded here) · [Confidence & Matching](../../03-ai/confidence-and-matching.md)

## Context

Round 5b, 2026-11-21. Vortex scanned Simba, a Labrador, on dev2. The answer offered Fofo, a beagle, three times (three registrations), and Simba either not at all or at 73 % behind them. His words, relayed by General: "we got two different breeds completely mixed, which is horrible." A Labrador must never be offered for a beagle, or the other way round. One row per dog comes second.

Measured on a read-only dump of dev2 (every photo re-embedded and re-classified with the live models; re-embedding reproduced the stored vectors at cosine 1.000):

- **Cosine alone cannot separate them.** Simba's photos against Fofo's: median 0.48, p90 0.60, max 0.64. Simba's photos against his own others: best match 0.56, 0.73, 0.77, 0.77. Across all different-dog pairs: median 0.19, p90 0.46, max 0.64; the registry's impostor max is 0.80. A beagle at 0.64 beats a Labrador's weakest own photo at 0.56.
- **The breed model separates them cleanly.** Fofo reads beagle top-1 on all 7 photos (0.43–0.97); Simba reads Labrador 0.72–0.95 on three and indie 0.71 on one. Top-3 overlap Σ min(p_scan, p_dog): same dog 0.56–0.95, Simba against the Fofo dogs 0.006–0.18.
- **Fofo ×3 is three documents**, by three accounts; two of them share an identical photo (cosine 1.00). Each took a row and, through the margin rule, Simba's band.
- The `low` rows ADR-0020 kept were, at the scores that reach `low`, strangers more often than near misses: the dev2 different-dog median is 0.19 and its p90 0.46.

## Decision

After ranking (ADR-0008/0029 unchanged) and before banding, `/v1/analyze` applies three rules. Removed rows leave the band computation too: a beagle is not a Labrador's twin, so it must not cost the Labrador its margin.

1. **The breed gate.** A candidate is removed when **all** of these hold:
   - the scan and the dog are both confident pure breeds: top-1 ≥ `breed_gate_min_confidence` (0.60) on each side, no `indie` or `mixed` label in either list, the scan's Indie/mix flag off, the dog's stored Indie/mix flag off, and the dog's top label a known slug;
   - their top-3 overlap Σ min(p_scan, p_dog) is below `breed_gate_max_overlap` (0.25);
   - its cosine is below `breed_gate_cosine_override` (0.80, above the measured impostor max): a near-identical photo beats a breed-model disagreement.

   The dog side is the dog's own breed: the registrant's `breedLabel`, else the estimate averaged over its registration photos. Never the one photo that matched, so one odd photo cannot exclude a dog. Indie, mixed or unknown on either side never removes anything, so community dogs, the product's main case and the classifier's weakest, keep ADR-0008's soft behaviour. Every removal is logged (`breed gate removed`: dogId, both top-1 labels and confidences, overlap, cosine). `BREED_GATE=off` turns the gate off with a container recreate on berry, or a `modal deploy` with that env on Modal; same code on both.
2. **One row per dog.** A candidate with any held photo at cosine ≥ `duplicate_photo_cosine` (0.97) to a photo of a better-ranked candidate is that dog registered again and is dropped. Different photos of one dog measured ≤ 0.87, so this merges only copies.
3. **The show floor.** Rows under `show_floor` (0.55, `band_mid`) are not returned on any band. Nothing left means an empty `candidates` list, and the app's honest "No match" (`_UnknownDogView` with no closest dog). This supersedes ADR-0020's "`low` carries ≤ 3 candidates". A `low` band whose rows clear the floor (a thin margin, say) still shows them, hedged as before.

The request log gains `top` (the first three dogIds and cosines), `breedGate` (rows removed, or `off`) and `duplicates` (rows merged). `PIPELINE_VERSION` becomes `2026-11-a`, so a field report says which ranking answered it.

## Consequences

- Replayed on the 21:38 IST scan's candidates, the gate removes the beagle registration that led (4sg) and the two other confident non-Labradors (a terrier and a spitz). Simba is then measured against about three rivals near 0.3: separation about 0.61, band `high`. The two July Fofo copies were archived at 16:21:58Z; with this change a bare `archivedAt` takes a dog out of search even while `status` still says `active`, which theirs does.
- A wrong breed estimate on both sides, both confident, could hide a true match below 0.80. The measured same-dog overlap floor (0.56) sits well above the gate's 0.25, and the log line exists so a hidden true match can be found and the numbers re-tuned.
- Fewer `low` results show a dog. The "closest we know" card ADR-0020 introduced now appears only when that dog scores ≥ 0.55.
- Breed is no longer purely soft: ADR-0008's budget (0.10 of `adjusted`) still governs ordering, but a confident disagreement now removes. Its reasoning (a hard filter would route Indie scans through the least reliable model) is respected by never gating Indie or mixed.
- No model change, no re-index, no app change.

## Alternatives considered

- **A larger embedder (dinov2-b)** to push the beagles below Simba. Not measured here, needs a full re-index, and the cosine overlap above is the kind a bigger model narrows rather than closes. Left for the `field-v1` bake-off.
- **A bigger `w_breed` penalty** instead of removal. A beagle at 0.64 would still take a row and, worse, still count as an impostor in the band.
- **Gating on the matching photo's breed.** One indie-looking photo of Simba would then have excluded him from his own scan.
