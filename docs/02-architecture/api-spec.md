# API Specification — AI Service

> **Purpose:** The authoritative contract between the Flutter app and the AI service: every endpoint, payload, error, and versioning rule.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Overview](overview.md) · [Identification Pipeline](../03-ai/identification-pipeline.md) · [Security](security.md) · [Data Model](data-model.md)

Both sides implement exactly this document: the app's `ai_client/` and the service's routers. A change here is a contract change — decision-log line required, and both implementations move together.

## Conventions

- Base path: `/v1` (breaking change ⇒ `/v2` + [ADR](decisions/README.md); additive fields are non-breaking and allowed).
- **Auth:** every endpoint except `/healthz` requires `Authorization: Bearer <Firebase ID token>`; the service verifies via Firebase Admin SDK ([Security](security.md#ai-service-authentication)).
- JSON everywhere except image upload (multipart). All responses UTF-8.
- IDs in payloads are Firestore document IDs.
- Numbers: similarity scores and confidences are floats in `[0,1]`.

## Error envelope (all non-2xx)

```json
{ "error": { "code": "NO_DOG_DETECTED", "message": "Human-readable detail" } }
```

| HTTP | `code` | Meaning / app behavior |
|---|---|---|
| 400 | `INVALID_IMAGE` | Unreadable/oversized upload → generic retake message |
| 401 | `UNAUTHENTICATED` | Missing/invalid/expired token → app refreshes token, retries once |
| 404 | `NOT_FOUND` | Unknown dogId/photoId on index calls |
| 422 | `NO_DOG_DETECTED` | Quality gate: no dog → "No dog found" + tips (S-06 REJECTED) |
| 422 | `PHOTO_NOT_ALLOWED` | The explicit-photo filter refused the photo ([ADR-0052](decisions/ADR-0052-photo-safety.md)) → "This photo can't be used on Snoutbook. Please choose another photo of the dog." Never retried |
| 422 | `LOW_QUALITY` | Dog found but unusable (`detail.reason`: `too_small` \| `too_blurry`) → targeted retake tip |
| 429 | `RATE_LIMITED` | Per-user limit exceeded (a minute's calls, or a day's scan and photo work: 500 on each server) → backoff message |
| 500 | `INTERNAL` | Unexpected → generic error, retry affordance |
| 503 | `WARMING_UP` | Cold start, model loading → patient message ("Waking up the dog finder…"), app retries with backoff ≤ 30 s |
| 503 | `SERVER_BUSY` | Berry only ([ADR-0032](decisions/ADR-0032-ai-service-on-berry.md)): the Pi is giving its CPU to its own work. Carries `Retry-After`; `detail.reason` ∈ `queue_full`, `load`, `load_with_viewers` ([ADR-0034](decisions/ADR-0034-scans-first-on-berry.md); `load_with_players` before it), `memory`. The app sends the request to the fallback once |
| 503 | `UPLOADS_UNAVAILABLE` | Photo writes only ([ADR-0052](decisions/ADR-0052-photo-safety.md)): `detail.reason` `no_filter` (the explicit-photo filter is not loaded) or `storage_cap` (the free-plan Storage cap is reached) → "That didn't save. Try again."; nothing is stored |
| 503 | `DRAINING` | Berry only (`AI_DRAIN`): every route, healthz included, while the Pi is maintained. Same handling as `SERVER_BUSY` |

## POST /v1/analyze

The scan. Multipart form: `image` (JPEG, ≤ 4 MB — client compresses per [ADR-0014](decisions/ADR-0014-client-side-image-compression.md)); optional field `geohash` (scanner's coarse location, precision 5, used only as a soft ranking signal and discarded — never stored by the service). From the camera it is the phone's cell. From a gallery photo it is the photo's own EXIF cell, or absent ([ADR-0029](decisions/ADR-0029-scan-area-breed-first.md)). Archived dogs are never candidates.

Optional field `source` ([ADR-0031](decisions/ADR-0031-pack-board.md)): `camera` or `gallery`; absent counts as `camera`. Only a camera scan can earn a pack-board meet; the match itself is the same either way.

Optional field `clientDetection` ([ADR-0025](decisions/ADR-0025-on-device-dog-check.md)): the phone already found the dog, and `image` is a square crop around it. JSON `{"source": "apple-vision", "confidence": 0.91, "bbox": [x, y, w, h], "frameArea": 0.34}`, where `bbox` is fractions of the **uploaded** image (top-left origin) and `frameArea` is the box's share of the **original** photo, which the crop no longer shows (it decides `too_small`). The service skips its detector only when the box passes the blur gate (measured by the service) and the breed model puts at least `client_box_min_dog_mass` of its full softmax on dog classes; any doubt runs the detector as if the field were absent. A malformed field is ignored, never a 400. Scans only: `/v1/index` always runs the service's detector.

**200 response:**

```json
{
  "detection": { "found": true, "bbox": [x, y, w, h], "source": "server", "quality": { "dogConfidence": 0.97, "bboxArea": 0.41, "sharpness": 0.83 } },
  "breed":     { "top": [ { "label": "indie", "confidence": 0.72 },
                          { "label": "labrador-retriever", "confidence": 0.11 } ],
                 "indieOrMix": true, "modelId": "breed-v1" },
  "match":     { "band": "high",
                 "candidates": [ { "dogId": "abc123", "score": 0.87, "nearby": true, "breedAgreement": 0.81 },
                                 { "dogId": "def456", "score": 0.61 } ] },
  "pipelineVersion": "2026-07-b",
  "confirmation": { "scanId": "Xq3…20 chars", "crop": "<base64 JPEG>" }
}
```

Semantics:

- `detection.source` (additive, [ADR-0025](decisions/ADR-0025-on-device-dog-check.md)) — `client` when the phone's box was used, `server` when the service's detector ran. With `client`, `bbox` is in pixels of the uploaded crop and `quality.dogConfidence`/`bboxArea` are the phone's numbers; `sharpness` is always the service's own.
- `match.band` ∈ `high` | `mid` | `low` — the **service** owns band policy ([ADR-0010](decisions/ADR-0010-confidence-bands.md), extended by [ADR-0019](decisions/ADR-0019-background-normalized-banding.md)); the app renders bands, it never re-derives them from scores.
- `candidates` is ≤ 3, best-first, already soft-re-ranked (breed + location, [ADR-0008](decisions/ADR-0008-soft-candidate-filtering.md)). Candidates are returned on **every** band, `low` included ([ADR-0020](decisions/ADR-0020-scan-always-surfaces-closest-dog.md)) — the band tells the app how loudly it may speak, not whether it may show anything. Rows under cosine 0.55, a confidently different pure breed, and a second registration of a dog already listed are left out ([ADR-0035](decisions/ADR-0035-breed-gate-show-floor.md)); empty candidates then mean "No match".
- `candidates[].nearby` (optional bool) — whether that dog's coarse home area is near where the scan happened. **Omitted means unknown**, not "far": either the request carried no `geohash` or the dog has no `approxLocation` on file. Clients must render it only when explicitly `true`; treating an omission as "not from around here" would turn a missing signal into a claim about the dog.
- `breed.top` labels come from the label space in [Breed Classification](../03-ai/breed-classification.md); the app maps labels to display strings via the `breeds` collection.
- **`pick=1`** (optional form field, [ADR-0038](decisions/ADR-0038-pick-the-dog.md)) — `match.areaScores` `[{dogId, score?, breedAgreement?}]`: the active dogs of the scan's geohash-5 cell and its 8 neighbours (other people's pets only with a pin on the map), no floor, no breed gate, sorted by `dogId`, at most 200 (`match.areaTruncated: true` when cut); absent without a `geohash`. `score` is absent for a dog with no indexed photo. `match.top` `{dogId, score}` is the first candidate, else the best-scored area dog. `modelId` is top-level. `meet` is always null and `confirmation` is present when candidates or area dogs exist. Without `pick=1` none of these appear.
- **`pick=2`** (optional form field, [ADR-0044](decisions/ADR-0044-area-quiz-dog-board-push.md)): the area quiz, with no ranking. The photo is checked and cropped; nothing is embedded, classified or searched. The answer is `{detection, pipelineVersion, confirmation?}` with no `match`, `breed` or `meet`. The receipt lists every active dog of the 9 cells unscored (`mode: 'area'`, at most `AREA_PICK_CAP` = 3000, not cut at random); the app ranks them by distance. `confirmation` is present on every signed-in scan, even with no dogs around (a pick may still name the caller's own or a met dog, or "none").
- `meet` (optional, [ADR-0031](decisions/ADR-0031-pack-board.md)) — `{ "dogId": "abc123", "points": 15, "first": true }` when this scan was the caller's first confident camera meet of someone else's dog (band `high`, top candidate, score under 0.97). Absent otherwise, and absent if recording it failed. A `mid` camera scan instead remembers its candidates for 10 minutes for `POST /v1/meets`.
- `candidates[].breedAgreement` (optional, [ADR-0036](decisions/ADR-0036-scan-confirmations.md)) — how far the scan's breed estimate and the dog's agree, Σ min(p_scan, p_dog) over shared labels, rounded to 4 places; ≥ 0.25 reads as "same breed". **Omitted** when either side has no breed estimate or is Indie/mixed.
- `confirmation` (optional, [ADR-0036](decisions/ADR-0036-scan-confirmations.md)) — present on a signed-in scan with at least one candidate once the service has written `scanReceipts/{scanId}` (bounded to 1.5 s; on any failure it is absent and the scan answers as before). `crop` is the scan's dog crop as base64 JPEG, long side ≤ 512 px, ≤ 140 KB; the app sends it back as the confirmation's `crop` bytes unchanged (its SHA-256 is on the receipt). A confirmation's `scan.rank` is the row's **0-based** index in `match.candidates`.
- The service is **stateless about scans**: recording the scan (Firestore `scans/{scanId}`, photo upload) is the app's job after this response.

## POST /v1/breed

The registration-time breed estimate ([F-009](../05-planning/features/F-009-breed-classification.md) T6, added 2026-07-28). Multipart form: `images` — **one to `BREED_MAX_PHOTOS` (default 5)** JPEGs, each ≤ 4 MB, all of the *same* dog. Answered with one aggregated estimate.

**200 response:**

```json
{
  "breed": { "top": [ { "label": "indie", "confidence": 0.66 },
                      { "label": "pit-bull", "confidence": 0.26 } ],
             "indieOrMix": true, "modelId": "breed-imagenet-dogclasses-v1" },
  "photosUsed": 3,
  "photosRejected": 1,
  "pipelineVersion": "2026-07-b"
}
```

Semantics:

- **Separate from `/v1/analyze` on purpose.** Analyze asks *who is this?* — it embeds, searches the gallery, and bands a match. At registration there is no dog to search for yet, and running a 1:N identity search to read a breed label would spend the expensive half of the pipeline on a question that never needed it. Breed is also the one stage whose failure is designed to be survivable ([identification pipeline](../03-ai/identification-pipeline.md#failure--edge-behavior-normative)), which is what makes it safe to expose alone.
- **Aggregation is the average of the raw class distributions**, not a vote over per-photo labels — then the display mapping and the Indie heuristic run on that average. This is the point of asking for several photos: a classifier with no Pariah class is differently wrong from each angle, and the shared mass across those guesses is the part carrying signal. A *flat average* is also exactly the evidence that says "not any one purebred", where per-photo voting would hand the decision to whichever single frame was most confident.
- `photosUsed` / `photosRejected` — the honesty channel. A photo the quality gate turns away is **skipped, not fatal**: registrants upload several photos precisely because some are bad. Clients should say which they are looking at; an estimate from 1 of 4 photos is a weaker claim than one from 4 of 4.
- **Errors:** `NO_DOG_DETECTED` / `LOW_QUALITY` only when *nothing* survived the gate — the first rejection's typed reason propagates, so the app can show the same targeted retake tip a scan would. `INVALID_IMAGE` (400) for an empty, oversized, or over-count request.
- The service is **stateless here**: nothing is written. Persisting the registrant's answer is the app's job, as `dogs/{dogId}.breedLabel`.

## POST /v1/dogs/{dogId}/photos/{photoId}/index

Registration-path indexing of one `body`/`face` photo the app already uploaded to Storage and recorded in Firestore.

**Authorization (normative, added 2026-07-28 — [BUG-009](../07-tracking/bugs.md)):** the caller must be the dog's `registeredBy`. Anything else — including a dog that does not exist — answers **`404 NOT_FOUND`**, never `403`: a 403 would confirm the dog exists and turn this endpoint into an id oracle. This is the only place in the system where a client can cause an Admin SDK write, and the Admin SDK bypasses `firestore.rules` by design, so the check here is not one endpoint being strict — it is the only thing standing where the rules layer cannot.

**Request:** `{ "storagePath": "…" }` — **accepted and ignored.** The service derives the object path from the URL (`dogs/{dogId}/photos/{photoId}.jpg`). The field remains in the schema only so existing app builds keep working; new clients should send `{}`. It used to be read straight out of the body and handed to Storage, which meant any readable object — the live service accepted `../../../etc/passwd` verbatim — could be embedded and filed under any dog.

**Behavior:** service fetches the image from the derived path, runs detect→crop→embed, writes `embedding`, `embeddingModelId`, `quality` onto the photo document (Admin SDK), adds the vector to the live FAISS index, and — if this is the dog's first indexed photo — writes `breedEstimate` onto the dog document.

**200:** `{ "indexed": true, "quality": { … }, "breedWritten": true }`
**Errors:** `NOT_FOUND` (not the caller's dog, no such dog, or no object at the derived path), `NO_DOG_DETECTED` / `LOW_QUALITY` (photo document is left embedding-less; app shows per-photo feedback in S-07a).

Idempotent: re-indexing the same photoId overwrites the same fields and replaces the vector.

The first photo of a dog that comes back `indexed: true` also records the registrant's pack-board add, once per dog ([ADR-0031](decisions/ADR-0031-pack-board.md)); a failure there never fails the index.

## DELETE /v1/dogs/{dogId}/photos/{photoId}/index

Removes the photo's vector from the live index. The app no longer calls it to delete a photo: it calls `DELETE /v1/dogs/{dogId}/photos/{photoId}` below, which does the doc, the Storage object and the vector together. **Same registrant-only authorization as the POST**, with the same 404-not-403 rule — this route returned `200 {"removed": true}` for any dog to any signed-in caller until 2026-07-28 ([BUG-009](../07-tracking/bugs.md)), which was identity denial for the whole corpus. **200:** `{ "removed": true }`. Missing vectors return 200 too — the index converges via rebuild-on-boot regardless ([ADR-0007](decisions/ADR-0007-faiss-firestore-canonical.md)).

## DELETE /v1/dogs/{dogId}/photos/{photoId}

Removes one photo of a registered dog (sb26, the dog page's **Remove**). Clients cannot delete Storage objects (storage.rules deny every client write) or vectors, so the service does all three. **Same registrant-only authorization and 404-not-403 rule as the index routes.** In one Firestore transaction it reads the dog's `primaryPhotoId` and its photo docs, checks the two rules below, and deletes the photo doc; then, best effort, the Storage object at `dogs/{dogId}/photos/{photoId}.jpg` and the doc's legacy `storagePath` (only under `dogs/{dogId}/`), then the vector.

- **Minimum:** a dog keeps at least `min_dog_photos` (default **2**, the register wizard's `kMinDogPhotos`) gallery photos (`body`/`face`, not drafts, not nose prints). The transaction makes two concurrent deletes unable to go below it.
- **Key photo:** the key photo (`primaryPhotoId`, else the oldest gallery photo) is never deleted here, because its hero and map thumbnail are cut on the phone. The app makes the next photo the key first (`setKeyPhoto`), then deletes.

**Request:** no body. **200:** `{ "removed": true }` (the vector result; also when the photo had no vector). **Errors:** `NOT_FOUND` (not the caller's dog, no such dog, no such gallery photo; the app reads it as "already gone"), `CONFLICT` (409) with `detail.reason` `too_few_photos` (and `detail.minimum`) or `key_photo`, `UNAUTHENTICATED`, `RATE_LIMITED`, `MODEL_WARMING_UP` (503, retried by the app).

## PUT /v1/dogs/{dogId}/photos/{photoId}

Supabase backend only ([ADR-0052](decisions/ADR-0052-photo-safety.md); on berry and on Modal, [ADR-0053](decisions/ADR-0053-modal-fallback-on-supabase.md)): the one way a dog photo is stored. The app sends it to the fallback on a connection error or a 5xx other than `UPLOADS_UNAVAILABLE`; a timeout (45 s) goes to the user. **Request:** the raw JPEG as the body (`Content-Type: image/jpeg`, ≤ 716 800 bytes). The caller must be the dog's registrant, or the dog must not exist yet (a registration's draft). An attached photo cannot be replaced; a draft can, by its sender. The explicit-photo filter scores it: below 0.25 it goes to `dog-photos`; from 0.25 it goes to the private `dog-photos-held` and waits for a review; from 0.85 nothing is stored. **200:** `{ "photoId": "p1", "held": false }`. **Errors:** `PHOTO_NOT_ALLOWED` (422), `INVALID_IMAGE` (not a JPEG, too large), `NOT_FOUND` (not the caller's dog, or a photo id already attached), `RATE_LIMITED` (`detail.reason` `daily_cap`, 60 a day), `UPLOADS_UNAVAILABLE` (503, `detail.reason` `no_filter` or `storage_cap`), `UNAUTHENTICATED`, `WARMING_UP` (retried by the app).

## POST /v1/images/check

Supabase backend only ([ADR-0052](decisions/ADR-0052-photo-safety.md), [ADR-0053](decisions/ADR-0053-modal-fallback-on-supabase.md)). It vouches for the inline images the app writes itself (the hero on `dogs`, the thumbnail on `map_pins`): the database refuses an inline image with no check recorded (P0452). **Request:** `{ "images": ["<base64 JPEG>", …] }`, one or two. Each must score below 0.25, because an inline image cannot be held. **200:** `{ "ok": true }`, and the sha256 of each image is recorded for 2 days. **Errors:** `PHOTO_NOT_ALLOWED` (422), `INVALID_IMAGE`, `UPLOADS_UNAVAILABLE` (503 `no_filter`), `UNAUTHENTICATED`.

## PUT /v1/me/avatar

Supabase backend only ([ADR-0053](decisions/ADR-0053-modal-fallback-on-supabase.md)). The caller's profile photo. **Request:** a square JPEG as the body (`Content-Type: image/jpeg`, ≤ 204 800 bytes; the app sends 512 px). It must score below 0.25: a profile photo is public at once and nobody reviews it, so nothing is held. A clean one is stored in the public `avatars` bucket under a new random name, set as `profiles.avatar_path`, and the previous one is deleted. **200:** `{ "avatarPath": "<uid>/<32 hex>.jpg" }`. **Errors:** `PHOTO_NOT_ALLOWED` (422; the old photo stays), `INVALID_IMAGE`, `NOT_FOUND` (no profile yet), `RATE_LIMITED` (`daily_cap`, 10 a day), `UPLOADS_UNAVAILABLE` (503 `no_filter` or `storage_cap`), `UNAUTHENTICATED`, `WARMING_UP` (retried by the app).

## DELETE /v1/me/avatar

Supabase backend only ([ADR-0053](decisions/ADR-0053-modal-fallback-on-supabase.md)). Takes the caller's profile photo off the profile and out of storage. **204**, also when there was none.

## DELETE /v1/dogs/{dogId}

"Delete for good" ([ADR-0030](decisions/ADR-0030-delete-for-good-and-archive.md)). The app asks the owner to type the dog's name first. **Same registrant-only authorization as the index routes**: not the caller's dog, no such dog, or a dog already deleted all answer **`404 NOT_FOUND`**, which the app reads as "already gone". In this order, the route checks the caller, removes every vector of the dog from the live index (so a warm container can never match it again), then erases through the Admin SDK everything under `dogs/{dogId}` at any depth, the `mapPins/{dogId}` doc and the dog document. An open report holds back its comment, or the whole dog when the dog itself is reported; the dog is then marked `deleted` and finished by the daily `purge_deleted` job.

**Request:** no body. **200:** `{ "deleted": true, "heldForReview": false }` (`true` when a report held part of it back; the owner sees the same "deleted"). **Errors:** `NOT_FOUND`, `UNAUTHENTICATED`, `MODEL_WARMING_UP` (503, retried by the app).

## DELETE /v1/dogs/{dogId}/index

Removes every vector of the dog from the live index at once ([ADR-0029](decisions/ADR-0029-scan-area-breed-first.md)). The app calls it when the registrant archives the dog; without it, the next reconcile (≤ 120 s) drops the dog anyway. Registrant only, with the same 404-not-403 rule as the photo routes. **200:** `{ "removed": true }`, also when the dog had no vectors. It writes nothing: Firestore stays canonical, and a restored dog returns on the next rebuild.

## POST /v1/meets

"Yes, it's X" after a "Could this be…?" scan ([ADR-0031](decisions/ADR-0031-pack-board.md)). **Request:** `{ "dogId": "abc123", "scanId": "s1" }`; `scanId` (optional, Duet M12, 2026-12-11) is the scan's `confirmation.scanId`: with it the call answers that scan's own offer (each person keeps the 3 newest offers for 10 minutes, so a second scan no longer replaces the first one's), and a pick scan's answer can't land on another scan; without it (older builds), the newest offer as before. It is a meet only if that dog was among the candidates of the caller's last `mid` camera scan, less than 10 minutes ago, is not the caller's own and was not met by them before. After a `pick=1` camera scan the same call needs that scan's stored `yes` pick, by the caller, for this dog, with a stored score below 0.97; one meet per scan ([ADR-0038](decisions/ADR-0038-pick-the-dog.md) § 4). **200:** `{ "meet": { "dogId", "points", "first" } | null, "dog": { "weekPickers", "firstThisWeek" } | null }` (`meet` null: nothing earned, never an error). After a `pick=2` scan the call needs only the caller's stored `yes` for this dog on that scan; it is a meet once per person per dog, and `dog` is its count on the dog board (once per person per dog per India day; `weekPickers` = other people this week), null when it counted nothing ([ADR-0044](decisions/ADR-0044-area-quiz-dog-board-push.md) § 3). **Errors:** `UNAUTHENTICATED`, `MODEL_WARMING_UP`.

## POST /v1/meets/undo

"Not {name}?" on a pick's reveal (round 8). **Request:** `{ "scanId": "s1" }`. **Response:** `{ "undone": true, "dogId": "abc123", "points": 15 }`, or `{ "undone": false, "dogId": null, "points": 0 }` when there is nothing the caller may take back (not their own `yes` pick of that scan, made more than 10 minutes ago, or reviewed already), one answer that says nothing about why. Undone means: the confirmation is deleted; the meet that pick made goes, with all its points (the picker's, the first-meet bonus, the owner's +3, week numbers only while it is still that week, never below 0); the dog board count it made goes and `dogScanDays` goes back to the mark it replaced; the day's confirmation it used is given back (`confirmQuota`); and the scan's offer opens again for what is left of the 10 minutes from the scan (not when a newer scan's offer is there), so the next pick counts as the first would have. It is one Firestore transaction: a meet landing on the same score meanwhile is kept, and two undos at once take it back once. Auth required (401 without). A push already sent for the pick is not taken back.

## PUT /v1/board/me

Refreshes `scores/{uid}.name` from the caller's display name (after a rename). Every name shows since [ADR-0044](decisions/ADR-0044-area-quiz-dog-board-push.md) § 5: the body may be empty, and an old build's `{ "showName": … }` is accepted and ignored. **200:** `{ "showName": true }` always. **Errors:** `UNAUTHENTICATED`.

## POST /v1/account/apple-revoke

Supabase backend only. App Store guideline 5.1.1(v): deleting an account made with Sign in with Apple also revokes its Apple tokens. Just before `delete_my_account`, the app asks Apple for a fresh authorization code (the person confirms once more) and sends it here; berry trades it at `appleid.apple.com/auth/token` for a refresh token and revokes that at `/auth/revoke`, signing as the app with the Sign in with Apple key (`APPLE_SIGNIN_KEY_FILE`, `_KEY_ID`, `_TEAM_ID`). **Request:** `{ "authorizationCode": "<code>" }` (1-2048 chars). **200:** `{ "revoked": true|false, "reason": "revoked" | "not configured" | "apple refused the code (<error>)" | "apple refused the revoke (<error>)" | "apple unreachable (<error>)" }`. Best effort: `revoked: false`, an error, or no answer (Modal has no such route) never stops the deletion. **Errors:** `UNAUTHENTICATED`, `RATE_LIMITED`, `INVALID_IMAGE` (a malformed body). The code is never logged.

## POST /v1/migrate/claim

Supabase backend only, during the move off Firebase ([ADR-0049](decisions/ADR-0049-supabase.md) § 8, [cutover runbook](../06-operations/supabase-cutover.md)). The cutover build calls it once, signed in to Supabase (anonymously or not), to take over the account the loader made for its old Firebase uid. **Request:** `{ "firebaseIdToken": "<the old Firebase ID token>" }`. The service checks it against Google's public certificates (RS256, `aud` the Firebase project, `iss` `https://securetoken.google.com/<project>`, not expired) and moves every row of that legacy uid to the caller in one transaction (`claim_legacy_account`). **200:** `{ "claimed": 12 }`, the number of rows moved; `0` when there is nothing to claim (already claimed, or the uid had no data), so a retry is harmless. **Errors:** `UNAUTHENTICATED` (no Supabase token, or the Firebase token fails a check), `SIGN_IN_INSTEAD` 409 (the old account has its own Apple/Google/email sign-in: sign in with that instead), `NOT_FOUND` on the Firebase backend, `CLAIM_UNAVAILABLE` 503 (Google's certificates out of reach: try again). The app gives up on this phone for good after a 401 that a fresh Supabase session doesn't fix, a 404 or another 4xx, and tries again after a 503, 408, 429 or no answer (#181). Removed in the build after the cutover.

## GET /v1/healthz

No auth. Without the key below the body is only `{ "status": "ok" }`, or the `SERVER_BUSY` / `DRAINING` 503 the app's failover reads (security review M10, 2026-12-11). The details come with auth off (local/dev) or with header `X-Health-Key` equal to the `HEALTH_DETAIL_KEY` secret (a secret in berry's `.env`; empty means nobody gets them): `{ "status": "ok", "indexSize": 1234, "pipelineVersion": "2026-07-a", "modelIds": { "detector": "...", "embedder": "...", "breed": "..." } }` — used by Cloud Run health checks and the deploy checklist ([Deployment](../06-operations/deployment.md)).

Optional fields ([ADR-0032](decisions/ADR-0032-ai-service-on-berry.md)), absent when they don't apply: `indexMode` (`"listen"` while Firestore listeners keep the gallery copy fresh, `"ttl"` when the timed rebuild does), `indexSyncedAt` (ISO time the copy last took Firestore's state), `reads` (`listenStarts`, `fullReads`, `docsRead`, `changesApplied`, `since`: Firestore reads this process has spent since it started, approximate), `load` (`inflight`, `queued`, `shed`: counts of `SERVER_BUSY` by reason).

## Non-goals of this API (V1)

No endpoints for: breed content (app reads `breeds` from Firestore directly), scan history, nose-print analysis ([ADR-0009](decisions/ADR-0009-nose-print-capture-now.md)), or batch operations. Additions require a decision-log line and, if they shift component responsibilities, an ADR.
