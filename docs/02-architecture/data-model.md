# Data Model

> **Purpose:** The authoritative definition of every collection, document, and field in Snoutbook — schemas, invariants, and who writes what.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Backend](backend.md) · [API Spec](api-spec.md) · [Security](security.md)

Any schema change lands here first, then in code, with a [Decision Log](../07-tracking/decision-log.md) line. Types are Firestore types; `?` marks optional fields (absent, never null). Timestamps are Firestore server timestamps.

## users/{userId}

Document ID = Firebase Auth UID. Created on first sign-in.

| Field | Type | Notes |
|---|---|---|
| `displayName` | string | 1–40 chars; shown as "Registered by …" attribution |
| `createdAt` | timestamp | server-set |

Email, password, and provider identities live in Firebase Auth only — never mirrored into Firestore. **Writes:** owner. **Reads:** any signed-in user (needed to render attribution).

## dogs/{dogId}

Document ID: auto. A dog's public identity.

| Field | Type | Notes |
|---|---|---|
| `name` | string | 1–40 chars, required |
| `status` | string | `active` \| `archived` (archived = hidden from search results, profile reachable by direct link; no hard deletes of identities in V1) |
| `sex` | string | `male` \| `female` \| `unknown` |
| `ageBand` | string | `puppy` \| `adult` \| `senior` \| `unknown` |
| `temperamentTags` | array\<string\> | controlled vocab: `friendly`, `shy`, `playful`, `food-loving`, `keeps-distance`, `avoid` (vocab changes are decisions) |
| `earNotch` | string | `yes` \| `no` \| `unsure` — ABC sterilization/vaccination marker ([Glossary](../00-meta/glossary.md#product-terms)) |
| `collar` | string | `yes` \| `no` \| `unsure` |
| `notes` | string? | ≤ 280 chars, registrant-written |
| `primaryPhotoId` | string | photoId used as the profile hero |
| `breedEstimate` | map? | written by AI service after first photo is indexed — see below |
| `breedLabel` | string? | ≤ 40 chars. The breed **the registrant confirmed**, as a display-space slug ([Breed Classification](../03-ai/breed-classification.md)). Pre-filled from `POST /v1/breed` during the wizard, editable there and from the profile, and freely omitted. Deliberately a *separate field* from `breedEstimate`: that one is what the model saw and only the AI service may write it, this one is what the person standing in front of the dog says and only the registrant may write it. Neither is derivable from the other, and collapsing them would destroy the distinction the display voice ("Looks mostly…" vs. a plain name) and the soft ranking signal both turn on. A slug rather than free text because it has to *join* — to the knowledge content and to a scan's breed agreement — and three spellings of "Indie" would be three breeds to the machine and one to a person. Rules validate length only: the vocabulary lives in the app and the service, and a stale client sending a retired label is a display problem, not a security one |
| `approxLocation` | map? | `{ geohash: string (exactly 5 chars, ≈ 4.9 km cell) }` — deliberately coarse; a disambiguation signal, never a tracker ([ADR-0008](decisions/ADR-0008-soft-candidate-filtering.md), [ADR-0012](decisions/ADR-0012-public-read-dog-profiles.md)). **Live since 2026-07-26**: the app captures it at registration when the device allows, and `firestore.rules` enforces the 5-character length — a longer string is a finer position and is rejected, which is where the privacy promise is actually enforced rather than merely stated. Absent for every dog registered earlier and for anyone who declined the permission; absence is *no signal*, never a ranking penalty. `areaLabel` stayed a **top-level** free-text field rather than moving inside this map — it is what a person typed, the geohash is what a device measured, and duplicating the label in two places would guarantee they drift |
| `nosePrintStatus` | string | `captured` \| `skipped` — drives profile nudge to re-capture |
| `registeredBy` | string? | userId; **removed** on account deletion (attribution becomes "a neighbor") |
| `createdAt` / `updatedAt` | timestamp | server-set |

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
| `uploadedBy` | string | userId |
| `createdAt` | timestamp | server-set |
| `embedding` | array\<number\>? | L2-normalized vector; **only** on `body`/`face` after indexing; dimension per `embeddingModelId` |
| `embeddingModelId` | string? | e.g. `megadesc-t-v1` — ties every vector to a [Model Registry](../03-ai/model-registry.md) row; mixed-model vectors must never be compared |
| `quality` | map? | `{ dogConfidence: number, bboxArea: number, sharpness: number }` from the [quality gate](../03-ai/identification-pipeline.md#stage-1--detection--quality-gate) |

**Writes:** create by the dog's registrant; `embedding*`/`quality` by AI service only. **Reads:** public (nose photos too — they're dog biometrics, not user data).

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

## breeds/{breedId}

Curated content, seeded from the repo — schema and content rules owned by the [Breed Knowledge Base](../03-ai/breed-knowledge-base.md); stored fields mirror its content schema (`name`, `aliases`, `summary`, `traits`, `interaction`, `safetyNotes`, `indiaContext`, `funFacts`). **Writes:** never from clients (seed script via Admin SDK). **Reads:** public.

## chatRooms/{roomId}

Added by [ADR-0018](decisions/ADR-0018-paw-pack-chats-in-v1.md). One breed-scoped Paw Pack Chat room. Document ID = a stable slug (`indie`, `labrador`, `pariah-mix`, …), **not** auto — so rooms are addressable, seedable, and idempotent to re-seed.

| Field | Type | Notes |
|---|---|---|
| `name` | string | Display name, e.g. "Indie Pack" |
| `breedId` | string? | References `breeds/{breedId}` where one exists; absent for general rooms |
| `description` | string | One line shown under the room title |
| `emoji` | string | Room avatar glyph — cheap identity, no image hosting |
| `sortOrder` | number | Fixed room ordering; **not** an activity ranking ([ADR-0018](decisions/ADR-0018-paw-pack-chats-in-v1.md) invariant 4: no ranked feed) |

**Writes:** never from clients — rooms are seeded via Admin SDK (`tools/seed_chat_rooms.dart` / Admin script). **Reads:** any signed-in user.

**Invariant:** the room set is a curated constant. Users cannot create rooms ([ADR-0018](decisions/ADR-0018-paw-pack-chats-in-v1.md) invariant 6).

**Deliberately absent:** `memberCount`, `messageCount`, `lastMessageAt`. Denormalized counters would need either Cloud Functions (excluded by [ADR-0004](decisions/ADR-0004-firebase-backend.md)) or client writes to a shared doc (an abuse vector: any client could forge activity). They are also engagement numbers, which invariant 1 forbids. Room previews are read with a 1-document query instead.

## chatRooms/{roomId}/messages/{messageId}

One message. Document ID: auto.

| Field | Type | Notes |
|---|---|---|
| `body` | string | 1–1000 chars; cleared to `''` on tombstone |
| `authorId` | string? | userId; **removed** on account deletion (attribution becomes "a neighbor") — mirrors `dogs.registeredBy` |
| `authorName` | string? | Denormalized display name at post time; removed on account deletion. Denormalized because rendering a room must not fan out a `users/` read per message |
| `createdAt` | timestamp | server-set; the only ordering |
| `deletedAt` | timestamp? | Tombstone. Set by the author (delete-own) or maintainer. Body is cleared; the row is retained so report trails and conversation shape survive |

**Writes:** create by any signed-in user with `authorId == uid`; **update denied** (messages are not editable — an edited message defeats a report trail); delete = tombstone by author or maintainer. **Reads:** any signed-in user — **not public**, unlike dogs.

**Invariants:** no reactions, no reply-threading, no read receipts, no edit history ([ADR-0018](decisions/ADR-0018-paw-pack-chats-in-v1.md) invariant 1). A tombstoned message renders as "message deleted", never as its old body.

## reports/{reportId}

A write-only drop box for UGC reports. Document ID: auto.

| Field | Type | Notes |
|---|---|---|
| `reporterId` | string | userId; must equal the caller's uid |
| `roomId` / `messageId` | string | What is being reported |
| `authorId` | string? | Copied from the message at report time — survives the author deleting it |
| `bodySnapshot` | string | Copy of the body at report time; the evidence, retained if the message is tombstoned |
| `reason` | string | `spam` \| `harassment` \| `hate` \| `unsafe-advice` \| `personal-info` \| `other` |
| `createdAt` | timestamp | server-set |

**Writes:** create by any signed-in user (`reporterId == uid`). **Reads:** **never from clients at any uid** — a reporter must not be able to enumerate reports, and a reported user must never learn who reported them. Maintainer reads via Admin SDK.

## users/{userId}/blocks/{blockedUserId}

A client-side mute list. Document ID = the blocked userId.

| Field | Type | Notes |
|---|---|---|
| `createdAt` | timestamp | server-set |

**Writes/Reads:** owner only. **Semantics:** blocking filters the blocked author's messages from the blocker's view *on the client*. It is not a relationship, produces no signal to the blocked user, and does not stop them posting ([ADR-0018](decisions/ADR-0018-paw-pack-chats-in-v1.md) invariant 3). An honest limitation: a determined blocked user is still readable by anyone else, and the blocker's own client is what enforces the mute.

## Cloud Storage layout

```
dogs/{dogId}/photos/{photoId}.jpg    body/face, ≤1280px JPEG (ADR-0014), EXIF-stripped
dogs/{dogId}/nose/{photoId}.jpg      nose prints, same treatment
scans/{scanId}.jpg                   scan captures
```

Storage rules mirror Firestore access (public read for dog images, owner-write; scans owner-only) — see [Security](security.md).

## Indexes

V1 queries need only single-field indexes (automatic): `dogs.registeredBy`, `scans.scannedBy` (+ `createdAt` ordering), `chatRooms.sortOrder`, and `messages.createdAt` (per-room subcollection ordering). Composite indexes are added when a query demands them and recorded here.

## Deletion semantics

- **Account deletion (F-014):** delete `users/{uid}` (incl. `blocks/*`), user's `scans/*` (+ scan photos), Auth record; dogs they registered persist with `registeredBy` removed; **chat messages persist with `authorId`/`authorName` removed** — the body survives, de-attributed. Full sequence in [Security § Data deletion](security.md#data-deletion).
- **Dog deletion:** V1 has none (archive instead) — identities are the product; deletion semantics for contested profiles is an open question (Q-005).
- **Message deletion:** tombstone only (`deletedAt` set, `body` cleared) — never a hard delete, so report trails survive the reported user deleting the evidence.
