# Backend Architecture

> **Purpose:** Defines how Snoutbook uses Firebase — which services, why, how data and files are organized, and the platform's limits we design around.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Overview](overview.md) · [Data Model](data-model.md) · [Security](security.md) · [ADR-0004](decisions/ADR-0004-firebase-backend.md)

Firebase is the entire backend: there is no custom server between the app and the data ([ADR-0004](decisions/ADR-0004-firebase-backend.md)). The only server we run is the [AI service](../03-ai/overview.md), and it exists solely because inference can't live in Firebase.

## Services used

| Service | Used for | Deliberately not used |
|---|---|---|
| **Firebase Auth** | Email/password + Google sign-in; identity for both Firestore rules and AI-service token verification | Phone auth (cost/abuse surface — future idea if India UX demands it) |
| **Cloud Firestore** | All structured data (canonical), including photo embeddings | — |
| **Cloud Storage** | Photos: body/face, nose prints, scan captures | Serving via public URLs (access is authenticated, see [Security](security.md)) |
| **Cloud Functions** | **Not used in V1** | Business logic stays in the app + AI service; one less runtime, one less deploy target. Revisit trigger: server-side invariants we can't trust clients with (e.g. community editing) |
| **Security Rules** | All authorization for Firestore + Storage | — |

Region: `asia-south1` (Mumbai) for Firestore, Storage, and Cloud Run — colocation keeps scan latency down and data in India.

## Data organization

Schemas, field tables, and invariants are owned by the [Data Model](data-model.md). Structure at a glance:

```
firestore:
  users/{userId}                      private-ish profile (displayName)
  dogs/{dogId}                        public dog identity + breed estimate + soft signals
    photos/{photoId}                  storage path + embedding vector + quality flags
  scans/{scanId}                      private scan records (who, when, outcome)
  breeds/{breedId}                    curated read-only knowledge content

storage:
  dogs/{dogId}/photos/{photoId}.jpg   body/face (embedded)
  dogs/{dogId}/nose/{photoId}.jpg     nose prints (stored, unmatched in V1)
  scans/{scanId}.jpg                  scan captures (retained for records + future evaluation)
```

Design notes:

- **Embeddings live on photo documents.** A ~400-float array per photo is well within Firestore's 1 MiB doc limit and makes Firestore the single canonical store the FAISS index rebuilds from ([ADR-0007](decisions/ADR-0007-faiss-firestore-canonical.md)).
- **`photos` is a subcollection**, not an array — photos carry embeddings and metadata and are written independently by the AI service.
- **No counters/aggregations in V1.** "You've named 4 dogs" is a client-side count of a small query; distributed counters are complexity we don't need yet.
- **`breeds` is content, not user data:** written only by the seeding process ([Breed Knowledge Base](../03-ai/breed-knowledge-base.md)), world-readable, never client-writable.

## Access model (summary — [Security](security.md) is canonical)

- Dogs + photos + breeds: public **read**; dog create by any signed-in user; dog/photo writes by the registrant only.
- `scans`, `users`: owner-only.
- The AI service uses the **Admin SDK** (service account) and bypasses rules — it is the only writer of `photos.*.embedding` and is trusted infrastructure, not a client.

## Platform limits we design around

| Limit | Design response |
|---|---|
| Firestore doc ≤ 1 MiB | Embeddings ~384 floats ≈ 4 KB — fine; never store images/base64 in Firestore |
| No native vector search in Firestore (at our budget) | FAISS in the AI service; Firestore stores the vectors ([ADR-0007](decisions/ADR-0007-faiss-firestore-canonical.md)) |
| Query = single collection, indexed fields | Access patterns are simple by design: by id, by `registeredBy`, by `scannedBy` — all single-field |
| Free tier quotas (reads/writes/day) | Pilot-scale fits Spark/low Blaze comfortably; budget + alerts in [Costs](../06-operations/costs.md) |
| Security rules can't do inference | Anything requiring judgment (duplicate detection, quality) happens in the AI service, not rules |

## Environments

`pawid-app-dev2` and `pawid-app-prod2` are separate Firebase projects with identical structure; rules and indexes are deployed from the repo via the Firebase CLI so both stay in sync ([Deployment](../06-operations/deployment.md), [Environments & Secrets](../04-engineering/environments-and-secrets.md)).
