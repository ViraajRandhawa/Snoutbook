# Data Model

> **Purpose:** The authoritative definition of every collection, document, and field in PawID — schemas, invariants, and who writes what.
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
| `approxLocation` | map? | `{ geohash: string (precision 5, ≈ 4.9 km cell), areaLabel: string }` — deliberately coarse; a disambiguation signal, never a tracker ([ADR-0008](decisions/ADR-0008-soft-candidate-filtering.md), [ADR-0012](decisions/ADR-0012-public-read-dog-profiles.md)) |
| `nosePrintStatus` | string | `captured` \| `skipped` — drives profile nudge to re-capture |
| `registeredBy` | string? | userId; **removed** on account deletion (attribution becomes "a neighbor") |
| `createdAt` / `updatedAt` | timestamp | server-set |

`breedEstimate` map: `{ top: [ { label: string, confidence: number } ] (≤3, desc), indieOrMix: bool, modelId: string }` — label space and `indieOrMix` semantics are owned by [Breed Classification](../03-ai/breed-classification.md).

**Writes:** create by any signed-in user; update by `registeredBy` only, except `breedEstimate` (AI service, Admin SDK). **Reads:** public.

**Invariants:** a dog visible in results has ≥ 1 photo with an embedding; `primaryPhotoId` always references an existing photo doc.

## dogs/{dogId}/photos/{photoId}

One document per body/face **or** nose photo.

| Field | Type | Notes |
|---|---|---|
| `type` | string | `body` \| `face` \| `nose` |
| `storagePath` | string | e.g. `dogs/{dogId}/photos/{photoId}.jpg` (nose: `dogs/{dogId}/nose/…`) |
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
| `outcome` | string | `match` \| `uncertain_confirmed` \| `uncertain_none` \| `no_match` \| `registered_new` \| `rejected` \| `error` |
| `matchedDogId` | string? | set for `match` and `uncertain_confirmed` (user's confirmation — valuable ground truth) |
| `candidates` | array\<map\>? | `[ { dogId, score } ]` ≤ 3, as returned by the service |
| `band` | string? | `high` \| `mid` \| `low` as returned |

**Writes/Reads:** owner only. Scan records double as labeled evaluation data: `uncertain_confirmed` rows are human-verified matches.

## breeds/{breedId}

Curated content, seeded from the repo — schema and content rules owned by the [Breed Knowledge Base](../03-ai/breed-knowledge-base.md); stored fields mirror its content schema (`name`, `aliases`, `summary`, `traits`, `interaction`, `safetyNotes`, `indiaContext`, `funFacts`). **Writes:** never from clients (seed script via Admin SDK). **Reads:** public.

## Cloud Storage layout

```
dogs/{dogId}/photos/{photoId}.jpg    body/face, ≤1280px JPEG (ADR-0014), EXIF-stripped
dogs/{dogId}/nose/{photoId}.jpg      nose prints, same treatment
scans/{scanId}.jpg                   scan captures
```

Storage rules mirror Firestore access (public read for dog images, owner-write; scans owner-only) — see [Security](security.md).

## Indexes

V1 queries need only single-field indexes (automatic): `dogs.registeredBy`, `scans.scannedBy` (+ `createdAt` ordering). Composite indexes are added when a query demands them and recorded here.

## Deletion semantics

- **Account deletion (F-014):** delete `users/{uid}`, user's `scans/*` (+ scan photos), Auth record; dogs they registered persist with `registeredBy` removed. Full sequence in [Security § Data deletion](security.md#data-deletion).
- **Dog deletion:** V1 has none (archive instead) — identities are the product; deletion semantics for contested profiles is an open question (Q-005).
