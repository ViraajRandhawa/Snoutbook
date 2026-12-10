# ADR-0052: Only berry writes dog photos, through an explicit-photo filter; photos can be reported and held

> **Purpose:** Records how no explicit or sexual image can become a dog photo, and how one that slips through is reported, hidden and taken down.
> **Class:** Permanent · **Status:** Accepted · **Amends:** [ADR-0049](ADR-0049-supabase.md) (photo writes move from the app to the service)
> **Up:** [ADR Index](README.md) · **Related:** [API spec](../api-spec.md) · [Data model](../data-model.md) · `supabase/migrations/20261210000500_photo_safety.sql` · `ai-service/app/pipeline/nsfw.py` · `ai-service/app/admin/supa/photo_review.py`

## Context

Vortex, 2026-12-10 (orders.log): "approved explicit-photo protection (server-only photo writes, NSFW filter on berry, report+takedown, backfill)". App Store guideline 1.2 asks an app with user content for a filter, a way to report, and a way to block. On Supabase ([ADR-0049](ADR-0049-supabase.md)) the app uploaded dog photos to Storage itself and wrote the hero and map thumbnail inline, so nothing between a phone and the public profile could look at a picture.

## Decision

1. **The service is the only writer of dog photos.** `PUT /v1/dogs/{dogId}/photos/{photoId}` (raw JPEG ≤ 700 KB) runs the filter and stores the photo. The hero and the map thumbnail stay inline on the dog and pin, but the app first sends them to `POST /v1/images/check`, which records the sha256 of each image the filter passed (`image_checks`). Part 2 of the migration drops the client insert policy on the `dog-photos` bucket and refuses (P0452) any inline image without a recorded check. Both routes go to the Pi only; Modal has no filter and is never a fallback for them.
2. **The filter is [Marqo/nsfw-image-detection-384](https://huggingface.co/Marqo/nsfw-image-detection-384)** (timm `vit_tiny_patch16_384`, Apache-2.0, 22.4 MB). It is pinned by revision and by the sha256 of `model.safetensors`, and it is baked into the image. It runs on the berry CPU beside the dog gate. Measured on berry (Pi 4, fp32): 4 threads median 725 ms and p95 1290 ms; 2 threads median 849 ms; +86 MB RSS. An int8 build was slower (1026 ms) and moved the scores by up to 0.067, so it was rejected.
3. **Thresholds on P(NSFW):** **≥ 0.85 refused** (`422 PHOTO_NOT_ALLOWED`, nothing stored); **≥ 0.25 held** (stored in the private `dog-photos-held` bucket, not public, not indexed, not on the map or the board) until a reviewer approves it; below that, public. The model's published eval gives NSFW recall of about 0.99 at 0.2–0.25 and precision of about 0.99 from 0.8. On 121 hard safe-for-work dog photos (puppies, bellies, baths, people holding dogs) the highest score was 0.17, so 0.25 leaves a margin. No explicit material was downloaded to test it. `images/check` refuses anything at or above 0.25, because an inline image cannot be held.
4. **Report a dog or a photo.** `reports` gains `photo_id`, target `photo` and reason `sexual`. A `sexual` report on the dog names its key photo. A photo is held at once when **3** distinct people have open reports on it (`app_limits.photo_report_hide_at`), or on one report from a trusted reviewer (`trusted_reviewers`) or an admin. A held key photo takes the hero and the map thumbnail with it (kept in `held_heroes` until approved), and a held photo cannot become the key photo (P0451).
5. **Review is a CLI on berry.** `python -m app.admin.supa.photo_review list|show|approve|remove|hold|trust|untrust|scan [--apply]`. The upkeep timer moves the bytes of new holds into the private bucket and sends Vortex one vping `question` per batch of new holds. `remove` deletes the photo and its embeddings, and settles its reports. `approve` puts the photo back.
6. **Backfill:** `photo_review scan` scores every stored photo, hero and thumbnail. `--apply` holds what is flagged and deletes nothing.
7. **Two-part migration.** Part 1 (`…000500`) only adds and is safe before the app build. Part 2 (`…000600`) removes the app's own writes and goes live with the build that uses the new routes. The service works with or without part 1 (a `to_regclass` guard on `photo_holds`).

## Consequences

- An upload now waits about 1 s of filter time on the Pi, and it fails when berry is down: there is no fallback, by design.
- A borderline photo still counts toward the 2..5 photos, but nobody else sees it until approved. The owner is told it is waiting for review.
- Firebase is frozen: its rules know neither photo reports nor `sexual`. The Firestore repository files a photo report as a report on the dog, with reason `other`.
- The filter guards new writes only from the build that ships part 2. Until then, the backfill and reports are the protection.
