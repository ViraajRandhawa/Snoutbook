# Data Model

> **Purpose:** The authoritative definition of every collection, document, and field in Snoutbook — schemas, invariants, and who writes what.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Backend](backend.md) · [API Spec](api-spec.md) · [Security](security.md)

Any schema change lands here first, then in code, with a [Decision Log](../07-tracking/decision-log.md) line. Types are Firestore types; `?` marks optional fields (absent, never null). Timestamps are Firestore server timestamps.

**Supabase (proposed, [ADR-0049](decisions/ADR-0049-supabase.md)):** the same model as Postgres tables, snake_case, lives in `supabase/migrations/` behind a switch. Until cutover this page stays the Firestore truth; the migrations follow it field by field, and a field change lands in both.

## users/{userId}

Document ID = Firebase Auth UID. Created on first sign-in.

| Field | Type | Notes |
|---|---|---|
| `displayName` | string | 1–40 chars; shown as "Registered by …" attribution |
| `createdAt` | timestamp | server-set |
| `avatar_path` | text? | Supabase only (`profiles.avatar_path`, migration `20261210000700_avatars.sql`): the profile photo, `<uid>/<32 hex>.jpg` in the public `avatars` bucket. Written only by the AI service (`PUT /v1/me/avatar`), after the explicit-photo filter; readable by anyone who can read the name. Each upload gets a new name, so a cached old photo never stands in for a new one. Taken off the profile by 3 distinct open `avatar` reports or one trusted reviewer |

Email, password, and provider identities live in Firebase Auth only — never mirrored into Firestore. **Writes:** owner. **Reads:** any signed-in user (needed to render attribution).

## dogs/{dogId}

Document ID: auto. A dog's public identity.

| Field | Type | Notes |
|---|---|---|
| `name` | string | 1–40 chars, required |
| `status` | string | `active` \| `archived` \| `deleted`. `archived`: hidden from everyone but the registrant (rules), off the map and never a scan match ([ADR-0029](decisions/ADR-0029-scan-area-breed-first.md)), kept until restored ([ADR-0030](decisions/ADR-0030-delete-for-good-and-archive.md)). `deleted`: written only by the AI service (Admin SDK) for a dog whose "Delete for good" an open report held back: a tombstone `{status, deletedAt, purgeHeldAt}`, or, when the report is on the dog itself, its fields with `registeredBy` moved to `deletedBy`. Clients can write only `active` and `archived` |
| `sex` | string | `male` \| `female` \| `unknown` |
| `ageBand` | string | `puppy` \| `adult` \| `senior` \| `unknown` |
| `temperamentTags` | array\<string\> | controlled vocab: `friendly`, `shy`, `playful`, `food-loving`, `keeps-distance`, `avoid` (vocab changes are decisions) |
| `earNotch` | string | `yes` \| `no` \| `unsure` — ABC sterilization/vaccination marker ([Glossary](../00-meta/glossary.md#product-terms)) |
| `collar` | string | `yes` \| `no` \| `unsure` |
| `notes` | string? | ≤ 280 chars, registrant-written |
| `primaryPhotoId` | string? | photoId of the **key photo**, the one people see first. Chosen by the registrant at registration (and from the profile); it is always the photo that commits in the same batch as the dog. Dogs registered before 2026-11-16 have none: their first photo is the key photo |
| `keyPhotoCrop` | map? | `{x, y, w, h}`, numbers 0..1: how the key photo is framed, as fractions of the photo as stored (top-left origin). 4:3 for a landscape photo, 3:4 for a portrait one, set by pan + pinch in the app. `photoBase64` (and so the map pin's `thumb`) is cut from this frame. Absent = centred |
| `keyPhotoFocus` | map? | `{x, y}`, numbers 0..1: the frame's centre, for surfaces that cover-crop the key photo to another shape. Starts on the dog's face when the phone finds one ([ADR-0025](decisions/ADR-0025-on-device-dog-check.md)). Absent = `{0.5, 0.5}`. Rules check shape only (security.md: a bad frame is a display problem) |
| `breedEstimate` | map? | written by AI service after first photo is indexed — see below |
| `breedLabel` | string? | ≤ 40 chars. The breed **the registrant confirmed**, as a display-space slug ([Breed Classification](../03-ai/breed-classification.md)). Pre-filled from `POST /v1/breed` during the wizard, editable there and from the profile, and freely omitted. Deliberately a *separate field* from `breedEstimate`: that one is what the model saw and only the AI service may write it, this one is what the person standing in front of the dog says and only the registrant may write it. Neither is derivable from the other, and collapsing them would destroy the distinction the display voice ("Looks mostly…" vs. a plain name) and the soft ranking signal both turn on. A slug rather than free text because it has to *join* — to the knowledge content and to a scan's breed agreement — and three spellings of "Indie" would be three breeds to the machine and one to a person. Rules validate length only: the vocabulary lives in the app and the service, and a stale client sending a retired label is a display problem, not a security one |
| `approxLocation` | map? | `{ geohash: string (exactly 5 chars, ≈ 4.9 km cell) }` — deliberately coarse; a disambiguation signal, never a tracker ([ADR-0008](decisions/ADR-0008-soft-candidate-filtering.md), [ADR-0012](decisions/ADR-0012-public-read-dog-profiles.md)). **Live since 2026-07-26**: the app captures it at registration when the device allows, and `firestore.rules` enforces the 5-character length — a longer string is a finer position and is rejected, which is where the privacy promise is actually enforced rather than merely stated. Absent for every dog registered earlier and for anyone who declined the permission; absence is *no signal*, never a ranking penalty. `areaLabel` stayed a **top-level** free-text field rather than moving inside this map — it is what a person typed, the geohash is what a device measured, and duplicating the label in two places would guarantee they drift |
| `city` | string? | ≤ 60 chars. The town or city `areaLabel` is in, typed in the location picker (round 3, 2026-11-20). It is what lets the phone's geocoder find "Indiranagar, Bengaluru" rather than a namesake elsewhere. Required in the picker unless the person drops a pin by hand. Absent on older dogs |
| `homeSource` | string? | `area` \| `pin` \| `here` \| `checked`: how the dog's place (`approxLocation`, and the map pin's cell) was set. `area` = looked up on the phone from `areaLabel` + `city`; `pin` = placed by hand on the map; `here` = the person tapped "I'm with the dog now" (the only way the phone's GPS sets a home); `checked` = the owner confirmed an older place. **Absent = set before round 3, from wherever the phone was**: the app offers the owner a one-time fix-up from the area text and lists any it can't find as "Check where X lives". No cell is stored here: the precise cell lives only on `mapPins` (signed-in read) |
| `placeSource` | string? | `here` \| `photo` \| `pinned` \| `typed` \| `upload` \| `conflict`: where the place came from ([ADR-0047](decisions/ADR-0047-place-trust.md)). Round 8 on; written with `placeConfidence`, and `homeSource` is still written from it for older builds. Absent = read `homeSource` |
| `placeConfidence` | string? | `high` (here, photo, pinned) \| `medium` (typed) \| `low` (upload, conflict). The rules check it matches `placeSource` |
| `placeEvidence` | map? | `{source, geohash}`: the clue that lost a conflict, as a 5-character geohash (~4.9 km) only. Absent when nothing disagreed. On Supabase it is kept in `dog_place_checks` (service only): the app sends `dogs.place_evidence` and a trigger moves it there |
| `kind` | string? | `street` \| `pet` — asked at registration, editable by the registrant. Decides the map pin's cell length and the "Show on map" default ([ADR-0023](decisions/ADR-0023-dog-map-pins.md)). Absent on dogs registered before 2026-11-16: such a dog has no map pin until its registrant picks a kind |
| `nosePrintStatus` | string | `captured` \| `skipped` — drives profile nudge to re-capture |
| `registeredBy` | string? | userId; **removed** on account deletion (attribution becomes "a neighbor") |
| `createdAt` / `updatedAt` | timestamp | server-set |
| `archivedAt` | timestamp? | server-set when the owner archives the dog, cleared on restore; shown in the owner's Archive. No clock any more: restore is allowed at any time ([ADR-0030](decisions/ADR-0030-delete-for-good-and-archive.md), which replaced ADR-0027's 30-day purge) |
| `deletedAt` / `purgeHeldAt` / `deletedBy` | timestamp / timestamp / string | Admin SDK only, on a `deleted` dog an open report holds: when the owner deleted it, when the eraser last ran, and who registered it (moved out of `registeredBy` so nobody can read it) |

`breedEstimate` map: `{ top: [ { label: string, confidence: number } ] (≤3, desc), indieOrMix: bool, modelId: string }` — label space and `indieOrMix` semantics are owned by [Breed Classification](../03-ai/breed-classification.md).

**Writes:** create by any signed-in user; update by `registeredBy` only, except `breedEstimate` (AI service, Admin SDK). **Reads:** public.

`photoBase64` (the denormalized list-card hero) is a **thumbnail**, ≤ 512 px on the longest edge and ≤ ~200,000 base64 characters — not the full photo. Until 2026-07-28 it was the full normalized photo, so its size was decided entirely by photo content: real photographs measure 236,000–492,000 characters against `firestore.rules`' 900,000-character cap, and the heroes actually stored in the live project measure 80–92 KB. That is real headroom, but it was held by luck rather than by design on a field every dog in the list view downloads ([BUG-015](../07-tracking/bugs.md)). Legacy dogs keep their existing heroes; nothing was migrated.

**Invariants:** a dog visible in results has ≥ 1 photo with an embedding; `primaryPhotoId` always references an existing photo doc.

## dogs/{dogId}/photos/{photoId}

One document per body/face **or** nose photo.

| Field | Type | Notes |
|---|---|---|
| `type` | string | `body` \| `face` \| `nose` |
| `storagePath` | string | e.g. `dogs/{dogId}/photos/{photoId}.jpg` (nose: `dogs/{dogId}/nose/…`). **TD-BETA-PHOTO:** until Cloud Storage is provisioned (billing-gated), docs instead carry `inlineData` (base64 JPEG ≤ 900 KB, F-004-normalized) — rules require exactly one of the two |
| `uploadedBy` | string | userId; `''` after the account is deleted ([ADR-0043](decisions/ADR-0043-account-leftovers.md)). Grants nothing |
| `createdAt` | timestamp | server-set |
| `draft` | bool? | `true` from the moment a registration photo is picked until Register creates the dog ([ADR-0045](decisions/ADR-0045-early-photo-upload.md)); then removed. Nobody can read a draft before its dog exists; Register deletes the drafts of removed photos in the dog's batch, and the app never lists one (`isDogPhoto`, [ADR-0046](decisions/ADR-0046-no-draft-under-a-public-dog.md)). The AI service never indexes a draft, and the upkeep job deletes drafts older than a day. Absent on every published photo |
| `crop` | map? | `{x, y, w, h}`, numbers 0..1, same shape as the dog's `keyPhotoCrop`: how this photo is framed (4:3 landscape, 3:4 portrait). The profile shows each photo at this frame. Set at registration for every photo; the registrant may re-frame any photo later (round 5). On the key photo it equals `keyPhotoCrop`. Absent = centred |
| `embedding` | array\<number\>? | L2-normalized vector; **only** on `body`/`face` after indexing; dimension per `embeddingModelId` |
| `embeddingModelId` | string? | e.g. `megadesc-t-v1` — ties every vector to a [Model Registry](../03-ai/model-registry.md) row; mixed-model vectors must never be compared |
| `quality` | map? | `{ dogConfidence: number, bboxArea: number, sharpness: number }` from the [quality gate](../03-ai/identification-pipeline.md#stage-1--detection--quality-gate) |

**Writes:** create by the dog's registrant, or as a `draft` by its sender before the dog exists (and the sender may rewrite or delete their own draft; the dog's batch removes the mark and deletes the strays, [ADR-0045](decisions/ADR-0045-early-photo-upload.md), [ADR-0046](decisions/ADR-0046-no-draft-under-a-public-dog.md)); the registrant may later update `crop` and nothing else; the uploader may set their own `uploadedBy` to `''`; `embedding*`/`quality` by AI service only. **Reads:** public (nose photos too — they're dog biometrics, not user data).

## scans/{scanId}

Private record of one scan attempt, written by the app after the [`/v1/analyze`](api-spec.md#post-v1analyze) response.

| Field | Type | Notes |
|---|---|---|
| `scannedBy` | string | userId |
| `createdAt` | timestamp | |
| `photoPath` | string? | `scans/{scanId}.jpg` — retained for history UI and future evaluation datasets ([AI Roadmap](../03-ai/ai-roadmap.md)); absent if upload failed |
| `outcome` | string | `match` \| `uncertain_confirmed` \| `uncertain_none` \| `weak_shown` \| `no_match` \| `registered_new` \| `rejected` \| `error`. `weak_shown` = a `low`-band closest dog was displayed as a hedged likeness ([ADR-0020](decisions/ADR-0020-scan-always-surfaces-closest-dog.md)); `no_match` now means only the empty gallery |
| `matchedDogId` | string? | set for `match` and `uncertain_confirmed` (user's confirmation — valuable ground truth) |
| `candidates` | array\<map\>? | `[ { dogId, score } ]` ≤ 3, as returned by the service |
| `band` | string? | `high` \| `mid` \| `low` as returned |

**Writes/Reads:** owner only. Scan records double as labeled evaluation data: `uncertain_confirmed` rows are human-verified matches.

## mapPins/{dogId}

Document ID = the dog's ID. **What the dog map shows, and nothing else** ([ADR-0023](decisions/ADR-0023-dog-map-pins.md)). Exists only while the dog is shown on the map: no document means not shown.

| Field | Type | Notes |
|---|---|---|
| `cell` | string | Geohash of the spot the registrant chose for the pin ([ADR-0033](decisions/ADR-0033-centred-pin-area.md)). **8 characters (≈ 38 × 19 m) for both kinds**; pins from older builds are 7 (street, ≈ 150 m) or 6 (pet, ≈ 1.2 × 0.6 km), and the rules still accept those, but nothing else. The map draws the pin at the cell's centre with a 100 m circle around it ([ADR-0048](decisions/ADR-0048-100m-circle.md)). Exact coordinates never leave the phone |
| `kind` | string | `street` \| `pet`; must equal the dog's `kind` |
| `name` | string | 1–40 chars; must equal the dog's `name` |
| `thumb` | string? | ≤ 96 px JPEG, base64, ≤ 12,000 chars, EXIF stripped; made on the phone from the dog's hero |
| `seenAt` | timestamp | server time the pin was last placed ("Seen here today", register, or a move); unchanged by a name or thumbnail edit |
| `expireAt` | timestamp? | **Legacy, street pins from older builds only.** Pins no longer expire ([ADR-0028](decisions/ADR-0028-dog-walk-and-lasting-pins.md)): the app writes none. The rules accept one only 27–29 days after `seenAt`, never on a pet, and the TTL policy still deletes those older pins on time |

No user id, no exact coordinates, no accuracy, no device data. **Writes:** the dog's registrant only, and only while the dog is `active` with a `kind`. **Reads:** signed-in users, queries of ≤ 200 documents (prefix range on `cell` for the visible area). **Deleted:** at once when the owner turns "Show on map" off, when the dog is archived or changes kind, and when the registrant deletes their account (and older builds' street pins at their legacy `expireAt`). The rules refuse a dog write that would leave its pin behind or out of step.

## breeds/{breedId}

Curated content, seeded from the repo — schema and content rules owned by the [Breed Knowledge Base](../03-ai/breed-knowledge-base.md); stored fields mirror its content schema (`name`, `aliases`, `summary`, `traits`, `interaction`, `safetyNotes`, `indiaContext`, `funFacts`). **Writes:** never from clients (seed script via Admin SDK). **Reads:** public.

## dogs/{dogId}/comments/{commentId}

Added by [ADR-0021](decisions/ADR-0021-dog-comments-replace-chat.md), replacing the chat collections of ADR-0018 (removed 2026-11-13). One comment on a dog's profile. Document ID: auto.

| Field | Type | Notes |
|---|---|---|
| `body` | string | 1–500 chars, not blank; cleared to `''` on tombstone |
| `authorId` | string | userId of the poster; set to `''` when the poster deletes their account |
| `authorName` | string | Display name at post time, 1–60 chars. Copied in so showing a dog's comments needs no `users/` read per comment. Set to `a neighbor` on account deletion |
| `createdAt` | timestamp | server-set; the only ordering (oldest first) |
| `deletedAt` | timestamp? | Tombstone. Set when the author deletes the comment or deletes their account. The row stays so report trails survive |

**Writes:** create by any signed-in user with `authorId == uid`, on a dog that exists. **No edits**: the only updates are the author's tombstone and the account-deletion clear (text and name both removed). No hard deletes. **Reads:** any signed-in user, **not public**, unlike the dog. A collection-group read rule on `comments` exists for account deletion.

**Invariants** ([ADR-0021](decisions/ADR-0021-dog-comments-replace-chat.md)): no likes, counts, replies or mentions; no list of comments across dogs. A tombstone renders as "Comment deleted.", never its old body.

## reports/{reportId}

A write-only drop box for reports. Document ID: auto.

| Field | Type | Notes |
|---|---|---|
| `targetType` | string | `comment` \| `dog`; Supabase also `photo` and `avatar` (a profile photo, seen on a dog's page: the database sets `authorId` to that dog's registrant and `bodySnapshot` to the photo's path) |
| `dogId` | string | The dog, or the dog the comment is on; must exist |
| `commentId` | string? | Present only when `targetType == 'comment'` |
| `photoId` | string? | Supabase only ([ADR-0052](decisions/ADR-0052-photo-safety.md)): the photo for target `photo`; a `sexual` report on a dog names its key photo. 3 distinct open reporters, or one trusted reviewer, hold the photo |
| `authorId` | string? | The comment's author or the dog's registrant at report time; absent if that person has deleted their account |
| `bodySnapshot` | string | ≤ 1000 chars. The comment text, or the dog's name, area and notes, copied at report time: the evidence, kept if the comment is deleted |
| `reason` | string | `spam` \| `harassment` \| `hate` \| `unsafe-advice` \| `personal-info` \| `other`; Supabase also `sexual` ([ADR-0052](decisions/ADR-0052-photo-safety.md)) |
| `reporterId` | string | userId; must equal the caller's uid |
| `createdAt` | timestamp | server-set |
| `expireAt` | timestamp | Set by the app to `createdAt` + 358 days; the rules accept 351–365 days from now (a week of phone-clock error). A Firestore **TTL policy** on `reports.expireAt` deletes the report after it passes: the privacy policy promises reports are kept up to a year. TTL is refused while billing is off, so `account_leftovers` deletes reports 358 days after `createdAt` |
| `handledAt` | timestamp? | Set by the maintainer (Admin SDK) when the report has been dealt with; clients cannot write it (the create allowlist omits it). A report without it is **open**, and an open report holds its comment, or its whole dog, back from "Delete for good" until it is handled ([ADR-0030](decisions/ADR-0030-delete-for-good-and-archive.md)) |

**Writes:** create by any signed-in user (`reporterId == uid`). **Reads:** **never from clients at any uid**. A reporter must not be able to list reports, and a reported person must never learn who reported them. The maintainer reads them via the Admin SDK.

## reportAlerts/{reportId}

Admin-only bookkeeping for the `report_alerts` Modal job (`deploy/modal/report_alerts.py`): one marker per report that reports@ has already been emailed about, so each report is in exactly one email. Document ID: the report's ID.

| Field | Type | Notes |
|---|---|---|
| `sentAt` | timestamp | When the email went out |
| `expireAt` | timestamp | `sentAt` + 30 days. The job only looks back 3 days, so an older marker does nothing; a **TTL policy** on `reportAlerts.expireAt` deletes it |

**Reads/writes:** clients never (the catch-all rule closes it). The job writes markers with the Firestore-only service account.

## users/{userId}/blocks/{blockedUserId}

A client-side mute list. Document ID = the blocked userId.

| Field | Type | Notes |
|---|---|---|
| `createdAt` | timestamp | server-set |

**Writes/Reads:** owner only. **Semantics:** blocking hides the blocked person's comments from the blocker *on the client*. It is not a relationship, the blocked person is not told, and it does not stop them posting ([ADR-0021](decisions/ADR-0021-dog-comments-replace-chat.md)). Anyone else can still read them, and the blocker's own app is what enforces the mute.

## users/{userId}/private/consent

Records only the owner may read. Document ID: `consent` (the only one allowed).

| Field | Type | Notes |
|---|---|---|
| `adultConfirmedAt` | timestamp | server-set; when the person ticked "I'm 18 or older" (Snoutbook is 18+, owner's ruling 2026-11-16) |

**Writes/Reads:** owner only; create once, never update; delete with the account. It is not on `users/{userId}` because that document is readable by every signed-in user. The app also remembers the confirmation on the device, so start-up doesn't wait for this read.

## scores/{uid}

A person's pack-board numbers ([ADR-0031](decisions/ADR-0031-pack-board.md)). Written only by the AI service; read by any signed-in person; deletable by its owner.

| Field | Type | Notes |
|---|---|---|
| `points`, `met`, `added` | int | All time |
| `weekKey` | string | ISO week in India time, e.g. `2026-W47`; the week the `week*` numbers belong to |
| `weekPoints`, `weekMet`, `weekAdded` | int | This week; an older `weekKey` reads as 0 |
| `name` | string | Always, since [ADR-0044](decisions/ADR-0044-area-quiz-dog-board-push.md): the display name, else the pseudonym the app derives from the uid |
| `hadHiddenName` | bool? | `true` where the old `showName` had kept the name off the board; the app tells that person once. `showName` is removed by the first write after round 7 |
| `addDay`, `addDayCount` | string, int | The 20-adds-a-day cap |
| `updatedAt` | timestamp | |

## dogScores/{dogId}

The dog board ([ADR-0044](decisions/ADR-0044-area-quiz-dog-board-push.md)): `{ scans, weekKey, weekScans, name, kind: street|pet, updatedAt }`. One count per `pick=2` pick that made a meet call, at most once per person per dog per India day; never the owner's own pick. No place: the app's area tab uses the map pins. Written only by the AI service; read by any signed-in person. The daily recount keeps `name` and `kind` current and deletes the score of an archived or gone dog.

## dogScanDays/{dogId}_{uid}

`{ dogId, uid, day, week, at, scanId?, prev? }`: the last day `uid` counted for `dogId`, used for the once-a-day guard and for "others this week". `scanId` is the pick that counted it and `prev` the mark it replaced (without its own `prev`), so `POST /v1/meets/undo` can put it back. Service only, no client access. Deleted by the daily recount 8 days after `at`.

## pushTokens/{uid}

`{ tokens: {<fcmToken>: {platform: ios|android, at}} (≤ 10), dogScanned: bool, updatedAt }` ([ADR-0044](decisions/ADR-0044-area-quiz-dog-board-push.md) § 6). Written by the owner's phone with merge, and every write sets `updatedAt` to the server time. Only the owner reads, writes or deletes it. The service reads it to push "your dog was scanned" (only while `dogScanned`) and removes the tokens FCM reports dead. The app deletes it with the account; `account_leftovers` deletes a gone account's tokens a day later.

## pushLimits/{key}

`{ day, at }`: the last India day a limited push went out, for `nearSeen_<gh5>` and `dogScanned_<dogId>`. Service only; deleted by the daily recount 2 days after `at`.

## meets/{uid}_{dogId}

`{ uid, dogId, at, week, first }`. One per person per dog, created (never overwritten) by the AI service. Readable and deletable by its `uid`. Deleted with the dog (`erase_dog`) and with the account.

## adds/{dogId}

`{ uid, dogId, at, week, day, counted }`. One per dog; `counted` is false past the day's cap. Readable and deletable by its `uid`.

## pendingMeets/{uid}

`{ dogIds, at, scanId? }`: the candidates of the person's last "Could this be…?" camera scan, good for 10 minutes. After a `pick=1` scan `dogIds` is empty and `scanId` is set ([ADR-0038](decisions/ADR-0038-pick-the-dog.md) § 4). Service only, except that its `uid` may delete it; the Modal job `expire_confirmations` deletes it after an hour ([ADR-0040](decisions/ADR-0040-answers-without-opt-in.md)).

## scanReceipts/{scanId}

What one signed-in scan returned ([ADR-0036](decisions/ADR-0036-scan-confirmations.md) § 1): `{ uid, rows: {dogId: {score, rank (0-based), breedAgreement | null}}, breedTop3, pipelineVersion, cropSha256, createdAt, expireAt }`. A `pick=1` scan adds `area: {dogId: {score | null, breedAgreement | null}}` (≤ 200, exempt from indexing), `topDogId`, `topScore` and `modelId` ([ADR-0038](decisions/ADR-0038-pick-the-dog.md) § 2). A `pick=2` scan writes `mode: 'area'`, `rows: {}`, every area dog unscored (≤ 3000) and those three null ([ADR-0044](decisions/ADR-0044-area-quiz-dog-board-push.md)). Written by the AI service only; no client access. TTL on `expireAt` (24 h). Firestore refuses TTL policies while billing is disabled, so until then the Modal job `expire_confirmations` (every six hours) deletes receipts an hour past `expireAt`; with billing, TTL gets there first and the job finds none.

## scanConfirmations/{scanId}

"Is this <dog>?" answers ([ADR-0036](decisions/ADR-0036-scan-confirmations.md); full field contract and rules there). One per scan, id = the receipt's `scanId`: `{ dogId, confirmerUid, ownerUid, answer: yes|no, status: pending|approved|rejected, crop (yes only, ≤ 150 000 bytes), scan {…equal to the receipt}, createdAt, reviewedBy?, reviewedAt?, learned? }`. The owner's own "yes" and every "no" are `approved` at once; anyone else's "yes" is `pending` until the admin decides ([ADR-0037](decisions/ADR-0037-confirmations-admin-review.md)). Reject removes the crop, and so does approving an answer without `trainingOk`. An owner's own plain "yes" made at or after `PLAIN_ANSWERS_CUTOFF` loses its crop to `expire_confirmations`, which writes `cropRemovedAt` ([ADR-0040](decisions/ADR-0040-answers-without-opt-in.md)). Only the sender and the admin read or delete a confirmation; the dog's owner never sees other people's. `learned` is service-only: `{vector: f32 bytes, modelId, addedAt}` or `{skipped: duplicate|crop_mismatch|bad_image, modelId, at}`; the newest 20 learned vectors per dog join the search gallery as `c:<scanId>`. Picks ([ADR-0038](decisions/ADR-0038-pick-the-dog.md) § 3) add a `pick` map (`answer` is then `yes` or `none`) and, on a none, a once-only `newDogId`; a none has no `dogId`, `ownerUid` or `crop`. A pick's yes may carry `trainingOk: true` (the app's teaching switch was on, which is its default ([ADR-0042](decisions/ADR-0042-teaching-on-by-default.md)); fixed at create, absent = no, [ADR-0039](decisions/ADR-0039-teaching-opt-in.md)); without it the pick is never learned and its approval removes the crop. An answer without a `pick` is in the gallery only if it was approved and learned before that cutoff; training labels need `trainingOk`. `pick.topDogId` becomes null when that dog is purged.

## confirmQuota/{uid}

`{ day, count ≤ 20, last }`: pending "yes" answers per person per UTC day, written in the same batch or transaction as each one. Readable and deletable by its `uid`.

## Cloud Storage layout

```
dogs/{dogId}/photos/{photoId}.jpg    body/face, ≤1280px JPEG (ADR-0014), EXIF-stripped
dogs/{dogId}/nose/{photoId}.jpg      nose prints, same treatment
scans/{scanId}.jpg                   scan captures
```

Storage rules mirror Firestore access (public read for dog images, owner-write; scans owner-only) — see [Security](security.md).

**Supabase ([ADR-0052](decisions/ADR-0052-photo-safety.md)):** only the AI service writes the `dog-photos` bucket. A held photo's bytes move to the private `dog-photos-held` bucket, and a `photo_holds` row hides it from `dog_photos` reads, the search index, the map and the board until a reviewer approves or removes it. `photo_checks` (one row per stored or refused upload: the daily cap), `image_checks` (sha256 of the inline images the filter passed, 2 days), `held_heroes` (a held key photo's hero and thumbnail) and `trusted_reviewers` are service-only tables.

## Indexes

V1 queries need only single-field indexes (automatic), apart from the composites in `firestore.indexes.json` (among them `dogs` `status` + `archivedAt`, unused since [ADR-0030](decisions/ADR-0030-delete-for-good-and-archive.md)): `dogs.registeredBy`, `scans.scannedBy` (+ `createdAt` ordering), `comments.createdAt` (per-dog subcollection ordering), and a collection-group field override on `comments.authorId` (account deletion finds a person's comments across dogs; `firestore.indexes.json`). The map queries `mapPins` by a range on `cell` only (single-field, automatic). `mapPins.expireAt` has a **TTL** field override in `firestore.indexes.json` (deletes older builds' street pins at their legacy expiry; [ADR-0023](decisions/ADR-0023-dog-map-pins.md), [ADR-0028](decisions/ADR-0028-dog-walk-and-lasting-pins.md)). The pack board adds three `scores` composites: `weekKey` ASC with `weekPoints` / `weekMet` / `weekAdded` DESC; all time uses single-field indexes. Scan confirmations add four `scanConfirmations` composites (a person's learned photos of a dog; admin review, `status` + `createdAt` DESC; the 30-day expiry, `status` + `createdAt` ASC, since a range on `createdAt` cannot use the DESC one; the service listener) and a TTL on `scanReceipts.expireAt` that keeps the field's ascending index, because `expire_confirmations` deletes receipts by a range on it until TTL can be enabled. Composite indexes are added when a query demands them and recorded here.

## Deletion semantics

- **Account deletion (F-014):** delete `users/{uid}` (incl. `blocks/*` and `private/consent`), user's `scans/*` (+ scan photos), Auth record; their pack-board `meets`, `adds` and `scores/{uid}`; the `scanConfirmations` they made and `confirmQuota/{uid}`; `pushTokens/{uid}` (by the app, else by `account_leftovers` a day later), while their `dogScanDays` go with the daily recount within 8 days ([ADR-0044](decisions/ADR-0044-area-quiz-dog-board-push.md)) (confirmations of their dogs made by others go with the `expire_confirmations` job once the dogs lose `registeredBy`); dogs they registered persist with `registeredBy` removed, and `uploadedBy` of their photos cleared (by the app, best effort, then by `account_leftovers`, which marks the dog `photosUnlinked`); **their comments are cleared**: body emptied, `authorId` set to `''`, `authorName` to `a neighbor`, tombstoned. Full sequence in [Security § Data deletion](security.md#data-deletion).
- **Map pins:** deleted when "Show on map" goes off, when the dog is archived or changes kind, and with the account; street pins no longer expire ([ADR-0028](decisions/ADR-0028-dog-walk-and-lasting-pins.md)); only older builds' pins carry a TTL `expireAt`. An Admin SDK archive skips the rules, so the maintainer deletes the pin by hand.
- **Dog deletion (updated 2026-11-21, round 3):** the owner either archives (hidden, kept, restore any time) or deletes for good: `DELETE /v1/dogs/{dogId}` on the AI service drops the dog's vectors from the index and erases everything under the dog, its map pin and the dog at once ([ADR-0030](decisions/ADR-0030-delete-for-good-and-archive.md)). Before that: a 30-day purge after Remove (ADR-0027, 2026-11-16), and before that no hard deletes in V1.
- **Scan confirmations ([ADR-0036](decisions/ADR-0036-scan-confirmations.md)):** deleted with the dog (`erase_dog`); a pending "yes" nobody reviews in 30 days is auto-rejected (`reviewedBy: 'auto'`, crop removed) by the Modal job `expire_confirmations` (app `snoutbook-upkeep`, every six hours), which also deletes any "yes" whose dog's `registeredBy` is no longer its `ownerUid`. Any delete takes the learned vector out of search.
- **Message deletion:** tombstone only (`deletedAt` set, `body` cleared) — never a hard delete, so report trails survive the reported user deleting the evidence.
- **Held deletes ([ADR-0030](decisions/ADR-0030-delete-for-good-and-archive.md)):** a comment with an open report outlives "Delete for good", and so does a dog reported itself, marked `deleted` (see `status`). The daily Modal job `purge_deleted` finds `status == 'deleted'` and finishes each one with the same routine once the report is handled. Reports are deleted after 358 days, open or not; a settled one loses the ids of deleted accounts ([ADR-0043](decisions/ADR-0043-account-leftovers.md)).
