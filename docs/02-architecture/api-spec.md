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
| 422 | `LOW_QUALITY` | Dog found but unusable (`detail.reason`: `too_small` \| `too_blurry`) → targeted retake tip |
| 429 | `RATE_LIMITED` | Per-user limit exceeded → backoff message |
| 500 | `INTERNAL` | Unexpected → generic error, retry affordance |
| 503 | `WARMING_UP` | Cold start, model loading → patient message ("Waking up the dog finder…"), app retries with backoff ≤ 30 s |

## POST /v1/analyze

The scan. Multipart form: `image` (JPEG, ≤ 4 MB — client compresses per [ADR-0014](decisions/ADR-0014-client-side-image-compression.md)); optional field `geohash` (scanner's coarse location, precision 5, used only as a soft ranking signal and discarded — never stored by the service).

**200 response:**

```json
{
  "detection": { "found": true, "bbox": [x, y, w, h], "quality": { "dogConfidence": 0.97, "bboxArea": 0.41, "sharpness": 0.83 } },
  "breed":     { "top": [ { "label": "indie", "confidence": 0.72 },
                          { "label": "labrador-retriever", "confidence": 0.11 } ],
                 "indieOrMix": true, "modelId": "breed-v1" },
  "match":     { "band": "high",
                 "candidates": [ { "dogId": "abc123", "score": 0.87, "nearby": true },
                                 { "dogId": "def456", "score": 0.61 } ] },
  "pipelineVersion": "2026-07-b"
}
```

Semantics:

- `match.band` ∈ `high` | `mid` | `low` — the **service** owns band policy ([ADR-0010](decisions/ADR-0010-confidence-bands.md), extended by [ADR-0019](decisions/ADR-0019-background-normalized-banding.md)); the app renders bands, it never re-derives them from scores.
- `candidates` is ≤ 3, best-first, already soft-re-ranked (breed + location, [ADR-0008](decisions/ADR-0008-soft-candidate-filtering.md)). Candidates are returned on **every** band, `low` included ([ADR-0020](decisions/ADR-0020-scan-always-surfaces-closest-dog.md)) — the band tells the app how loudly it may speak, not whether it may show anything. Empty candidates mean there genuinely are none (empty index / no neighbors), never a filtered-out weak match.
- `candidates[].nearby` (optional bool) — whether that dog's coarse home area is near where the scan happened. **Omitted means unknown**, not "far": either the request carried no `geohash` or the dog has no `approxLocation` on file. Clients must render it only when explicitly `true`; treating an omission as "not from around here" would turn a missing signal into a claim about the dog.
- `breed.top` labels come from the label space in [Breed Classification](../03-ai/breed-classification.md); the app maps labels to display strings via the `breeds` collection.
- The service is **stateless about scans**: recording the scan (Firestore `scans/{scanId}`, photo upload) is the app's job after this response.

## POST /v1/dogs/{dogId}/photos/{photoId}/index

Registration-path indexing of one `body`/`face` photo the app already uploaded to Storage and recorded in Firestore.

**Request:** `{ "storagePath": "dogs/abc123/photos/p1.jpg" }`

**Behavior:** service fetches the image from Storage, runs detect→crop→embed, writes `embedding`, `embeddingModelId`, `quality` onto the photo document (Admin SDK), adds the vector to the live FAISS index, and — if this is the dog's first indexed photo — writes `breedEstimate` onto the dog document.

**200:** `{ "indexed": true, "quality": { … }, "breedWritten": true }`
**Errors:** `NO_DOG_DETECTED` / `LOW_QUALITY` (photo document is left embedding-less; app shows per-photo feedback in S-07a), `NOT_FOUND`.

Idempotent: re-indexing the same photoId overwrites the same fields and replaces the vector.

## DELETE /v1/dogs/{dogId}/photos/{photoId}/index

Removes the photo's vector from the live index (used when a registrant deletes a photo; Firestore/Storage deletion is the app's job first). **200:** `{ "removed": true }`. Missing vectors return 200 too — the index converges via rebuild-on-boot regardless ([ADR-0007](decisions/ADR-0007-faiss-firestore-canonical.md)).

## GET /v1/healthz

No auth. `{ "status": "ok", "indexSize": 1234, "pipelineVersion": "2026-07-a", "modelIds": { "detector": "...", "embedder": "...", "breed": "..." } }` — used by Cloud Run health checks and the deploy checklist ([Deployment](../06-operations/deployment.md)).

## Non-goals of this API (V1)

No endpoints for: breed content (app reads `breeds` from Firestore directly), scan history, nose-print analysis ([ADR-0009](decisions/ADR-0009-nose-print-capture-now.md)), or batch operations. Additions require a decision-log line and, if they shift component responsibilities, an ADR.
