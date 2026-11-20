# ADR-0029: A scan checks dogs in its area and of its breed first; archived dogs never match

> **Purpose:** Records how a scan uses its coarse location and breed to narrow the search before the whole index decides, how a gallery photo is located, and why a removed dog can no longer come back as a match.
> **Class:** Permanent · **Status:** Proposed
> **Up:** [ADR Index](README.md) · **Related:** [Confidence & Matching § Area and breed first](../../03-ai/confidence-and-matching.md#area-and-breed-first) · [API § DELETE /v1/dogs/{dogId}/index](../api-spec.md#delete-v1dogsdogidindex) · [ADR-0008](ADR-0008-soft-candidate-filtering.md) (soft signals) · [ADR-0014](ADR-0014-client-side-image-compression.md) (EXIF stripped) · [ADR-0027](ADR-0027-archived-dog-purge.md) (removed dogs)

## Context

Round 3 ("a smarter scan", 2026-11-20). Three gaps, measured before anything was changed:

- **Archived dogs still matched.** Nothing filtered `dogs.status` at query time. On dev data, 7 of 11 re-scans with no location had an archived dog in their top 3.
- **Location and breed only nudged.** `w_breed` + `w_geo` (0.04 + 0.06) already spend [ADR-0008](ADR-0008-soft-candidate-filtering.md)'s 0.10 budget. A nearby dog of the right breed that sat outside the global top-k was never even considered.
- **A gallery scan sent the wrong place.** With no geohash from the screen, the scan asked for the phone's *current* cell, which says nothing about where an old photo was taken.

## Decision

1. **Archived and deleted dogs are out of the index.** Each index rebuild (boot, and the 120 s reconcile) also streams `dogs` with only `status`, `approxLocation`, `breedLabel` and `breedEstimate`. Only photos of dogs that exist and are `active` are indexed. Ranking skips an inactive dog as a second guard. A photo indexed for an archived dog is stored but not searchable. **`DELETE /v1/dogs/{dogId}/index`** (registrant only, 404 otherwise) removes a dog's vectors at once. The app can call it on archive; otherwise the next reconcile drops the dog within 120 s. A restore comes back on the next rebuild.
2. **The prior set.** For each scan, the service builds the set of active dogs that are **in the scan's area** (home cell within `geo_near_km` = 6 km) **and breed-compatible**. With only one of the two signals, that signal alone decides. With neither, there is no prior and the scan is unchanged.
3. **Breed-compatible never excludes a dog wrongly.** A dog is compatible if either side has no breed, either side is Indie or mixed (the scan's own Indie/mix flag, an `indie` label, or an owner's `mixed`), or their top-3 labels share one. Only two confident, disjoint pure breeds are incompatible. Dogs with no location on file are never "in the area", but they are never pushed down either.
4. **Search wider, rank gently.** Search takes the global top-k **plus** up to `prior_top_k` (20) photos from prior dogs, so a local dog outside the global top-k is still scored. In ranking, a prior dog whose raw cosine is at least `prior_floor` (0.50) gets `w_prior` (0.06) for **ordering only**. Below the floor, the whole index decides, so a dog seen far from home is still found.
5. **It cannot make a match.** Bands still read the raw cosine ([BUG-012/013](../../07-tracking/bugs.md)). A prior dog placed ahead of a higher-raw outsider makes the margin negative, so the band can be `mid` at most (`test_preferring_a_local_dog_can_never_make_a_high_band`). `w_prior` sits outside ADR-0008's 0.10 budget for this reason: it can reorder, but it can never manufacture or hide a `high`.
6. **No Firestore reads per scan.** Dog meta lives in memory from the last rebuild. The old per-scan candidate lookups are gone.
7. **Where a scan is.** The camera sends the phone's geohash-5 cell, and a scan with location denied still runs with no cell. A **gallery** photo sends the geohash-5 cell from **its own EXIF GPS**, read on the phone from the picked bytes before `normalizeImage` strips them ([ADR-0014](ADR-0014-client-side-image-compression.md)). Without GPS (a screenshot, a forwarded image, location turned off in the picker), it sends **no** location, never the current one. Only the 5-character cell leaves the phone. The coordinate stays in memory for one call and is never stored or sent.

## Evidence (dev data, 2026-11-20)

The eval is a read-only `modal run` of `scripts/scan_eval.py` through `deploy/modal/scan_eval.py`. Firestore writes raise and Storage is never touched. It runs on 2 cores and 3 GiB with a 20 min hard timeout. It took 41 s of work (~90 s with start-up) and cost **$0.0017** by Modal's billing report. The data was 10 dogs (9 active, 1 archived with 3 indexed photos) and 33 photos with bytes. That gives 14 leave-one-out re-scans from 5 dogs, of which 3 re-scans have a home cell, and 6 to 14 stranger (leave-one-dog-out) queries.

| Scenario | Metric | Before | After |
|---|---|---|---|
| No location (11) | top-1 / top-3 | 36.4 % / 63.6 % | 36.4 % / **90.9 %** |
| | wrong `high` / stranger `high` | 18.2 % / 35.7 % | 18.2 % / 35.7 % |
| | archived dog in top 3 | 7 | **0** |
| At home cell (3) | top-1 / top-3 | 0 % / 33.3 % | **33.3 %** / **100 %** |
| | wrong `high` / stranger `high` | 66.7 % / 66.7 % | **33.3 %** / **50.0 %** |
| | archived dog in top 3 | 3 | **0** |
| Far cell (11) | all | same as no location | same as no location |
| Time | dog lookups per scan | 5.2 Firestore reads, 1 726 ms mean, 2 775 ms p95 | **0 reads**, search + rank 0.13–0.26 ms |

Grid: `w_prior` 0.04–0.12 × `prior_floor` 0.40/0.50/0.60. At floor 0.50 every weight scored the same. Floor 0.40 won one more home re-scan at w ≥ 0.06, and nothing got worse anywhere. The chosen values are **0.06 / 0.50**: the smallest weight that takes the floor-0.40 gain, with the safer floor until field data exists. Most of the top-3 gain is the archived filter. The prior's own effect rests on 3 re-scans and is **not** significant. No query dog in dev data is flagged Indie or mixed, so the Indie rule is pinned by tests, not by this eval.

## Consequences

- Each rebuild reads every dog document once more, with only the meta fields. That is at most as many reads as the photo read it already does (every dog has at least one photo), and only when a scan finds the index older than 120 s. In return, a scan's ~5 reads are gone. Recorded against TD-004's read budget.
- Snoutbook 4's archive and delete flows should call `DELETE /v1/dogs/{dogId}/index` for an immediate effect. Without it, the effect comes within 120 s.
- Gallery GPS on iOS: `image_picker_ios` (PHPicker, `requestFullMetadata` on by default) copies the original's metadata into the JPEG it hands back. It has not been checked on a device yet. If a build shows gallery scans arriving with no cell, the fallback is the asset's location through a photo-library plugin.
- `w_prior` and `prior_floor` must be re-measured on field data (the calibration procedure in [Confidence & Matching](../../03-ai/confidence-and-matching.md#calibration-procedure-m3-task-repeat-after-any-embedder-change)), and the Indie rule with real Indie re-scans.

## Alternatives considered

- **Hard filter to the area or the breed.** Rejected: a dog photographed away from home, or a mis-guessed breed, would vanish. The prior widens the search and reorders, but never removes anything.
- **Raise `w_geo`/`w_breed`.** Rejected: that breaks ADR-0008's bound, and it still cannot reach a dog outside the top-k.
- **Read the dog's status per scan.** That was the measured "before": ~1.7 s and ~5 reads a scan on the free tier.
- **Send the phone's current cell for gallery photos.** Rejected: it is wrong for any photo not taken here and now, and it leaks where the person is for no gain.
