# Security & Privacy

> **Purpose:** Defines authentication, authorization, the trust boundary around the AI service, privacy commitments, and abuse handling for V1.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Backend](backend.md) · [API Spec](api-spec.md) · [Data Model](data-model.md) · [ADR-0012](decisions/ADR-0012-public-read-dog-profiles.md)

Security posture for V1: **small attack surface over sophisticated defenses.** No custom auth, no tokens we mint ourselves, no admin UI, no user-to-user interaction surface.

## Authentication

- **Users:** Firebase Auth — email/password and Google sign-in. Password policy: Firebase default + 8-char minimum client-side. Email verification is *not* required in V1 (friction vs. a pilot's abuse risk; revisit at scale — noted in [risks](../07-tracking/risks.md)).
- **App → AI service:** the app sends the user's Firebase **ID token** on every call; the service verifies it with the Admin SDK (`verify_id_token`) and rejects otherwise ([API Spec](api-spec.md#conventions)). No API keys to leak or rotate.
- **AI service → Firebase:** a dedicated service account. On Cloud Run this is ambient (attached service account, no key file); locally via `GOOGLE_APPLICATION_CREDENTIALS` pointing to a dev-project key that is gitignored ([Environments & Secrets](../04-engineering/environments-and-secrets.md)).

### The trust boundary

```
untrusted: Flutter app (any build could be modified)
──────────────────────────────────────────────────────
trusted:   Firebase security rules · AI service (verifies tokens; Admin SDK writes)
```

Consequences: rules must stand alone (assume a hostile client speaking raw Firestore protocol); the AI service validates every input (image size/format, path shape `dogs/{dogId}/…`, IDs exist) because a valid token does not make a request honest; the service is the **only** writer of `embedding*`, `quality`, and `breedEstimate` fields.

## Authorization (Firestore & Storage rules)

Rules live in the repo (`firebase/` config deployed via CLI — [Deployment](../06-operations/deployment.md)) and encode exactly the [Data Model](data-model.md) access columns:

| Path | Read | Create | Update/Delete |
|---|---|---|---|
| `users/{uid}` | signed-in | owner (uid match) | owner |
| `dogs/{dogId}` | **public** | signed-in, with schema validation (required fields, string lengths, vocab membership) | registrant only; `breedEstimate`/embedding fields client-write-**denied** |
| `dogs/{dogId}/photos/{photoId}` | public | dog's registrant | registrant; `embedding*`/`quality` client-write-denied |
| `scans/{scanId}` | owner | owner (scannedBy == uid) | owner |
| `breeds/{breedId}` | public | never | never |
| Storage `dogs/**` | public | registrant, content-type image/jpeg, ≤ 4 MB | registrant |
| Storage `scans/{scanId}.jpg` | owner | owner, same constraints | owner |

Rules validate **shape**, not truth: length limits, enum membership, type checks, size caps. They are tested with the Firebase emulator ([Testing Strategy](../04-engineering/testing-strategy.md)) and audited as an M5 exit criterion.

## Privacy commitments

1. **Dogs are public; people are not.** A profile exposes at most a registrant's display name — never email, UID linkage lists, or activity ([ADR-0012](decisions/ADR-0012-public-read-dog-profiles.md)).
2. **EXIF (incl. GPS) is stripped client-side** from every uploaded image ([ADR-0014](decisions/ADR-0014-client-side-image-compression.md)).
3. **Location is coarse by construction:** geohash precision 5 (≈ 4.9 km) + free-text area label, optional, on dogs only. Scanner geohash sent to `/v1/analyze` is used for ranking and discarded. No location history exists for any person and no fine location for any dog.
4. **Scan history is private** to the scanner.
5. **Bystanders in photos:** capture guidance says fill the frame with the dog; matching uses the detector crop. Full photos are still stored — an accepted V1 limitation ([known-limitations](../07-tracking/known-limitations.md)); user-facing guidance is the mitigation.
6. **Safety disclaimer:** interaction advice is general guidance; the app states it plainly (S-11 links, first-run). Content rules: [Breed Knowledge Base](../03-ai/breed-knowledge-base.md).

## Data deletion

Account deletion (F-014), in order: delete user's `scans/*` docs + `scans/*.jpg` photos → delete `users/{uid}` → strip `registeredBy` from their dogs (attribution becomes "a neighbor") → delete the Auth record. Dogs and their photos persist: they are community identities, not user content — stated in the deletion confirmation copy. Orphaned-write races are tolerated and swept by hand at pilot scale (TD in [tech-debt](../07-tracking/tech-debt.md) if it recurs).

## Abuse cases considered (V1 answers)

| Abuse | V1 answer |
|---|---|
| Junk/prank registrations (not-a-dog, offensive names) | Quality gate blocks dog-less photos at registration; names ≤ 40 chars; no report button yet — pilot moderator (us) archives via Admin; report flow is a [future idea](../01-product/future-ideas.md) |
| Scraping public dog data | Accepted for V1 (it's public by design); no enumeration API is exposed by the app |
| Token replay from a modified app | Tokens are short-lived, per-user; rate limiting per uid at the service (`RATE_LIMITED`) caps damage |
| Oversized/malformed uploads | 4 MB cap + content-type checks in rules and service |
| Poisoning matches (registering someone's photo as a different dog) | Low incentive at pilot scale; duplicate-guard surfaces existing matches during registration; accepted residual risk (R-registry) |

## Secrets inventory

No secrets ship in the app (Firebase client config is not secret). Service-side: the service account (ambient on Cloud Run) and nothing else. Full table: [Environments & Secrets](../04-engineering/environments-and-secrets.md).
