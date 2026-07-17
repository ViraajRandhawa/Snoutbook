# Security & Privacy

> **Purpose:** Defines authentication, authorization, the trust boundary around the AI service, privacy commitments, and abuse handling for V1.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Backend](backend.md) · [API Spec](api-spec.md) · [Data Model](data-model.md) · [ADR-0012](decisions/ADR-0012-public-read-dog-profiles.md)

Security posture for V1: **small attack surface over sophisticated defenses.** No custom auth, no tokens we mint ourselves, no admin UI.

> **Amended 2026-07-15 by [ADR-0018](decisions/ADR-0018-paw-pack-chats-in-v1.md):** V1 *does* have a user-to-user interaction surface — Paw Pack Chats ([F-015](../05-planning/features/F-015-paw-pack-chats.md)), breed-scoped chat rooms. This is the single largest privacy/safety surface in the product: it exposes **people, in their own words, to each other**. It is kept small by construction (seeded rooms only, no DMs, no user profiles, no engagement mechanics) and carries a mandatory moderation floor — see [User-generated content](#user-generated-content-paw-pack-chats).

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
| `chatRooms/{roomId}` | signed-in | never (seeded via Admin SDK) | never from clients |
| `chatRooms/{roomId}/messages/{messageId}` | signed-in | signed-in, `authorId == uid`, body 1–1000 chars, room exists | **delete:** author only (`deletedAt` tombstone). **update:** denied — messages are not editable |
| `reports/{reportId}` | never from clients (write-only drop box; maintainer reads via Admin) | signed-in, `reporterId == uid`, valid reason enum | never |
| `users/{uid}/blocks/{blockedUid}` | owner | owner | owner |
| Storage `dogs/**` | public | registrant, content-type image/jpeg, ≤ 4 MB | registrant |
| Storage `scans/{scanId}.jpg` | owner | owner, same constraints | owner |

Chat rules are **signed-in read, never public** — deliberately stricter than dogs. A dog is a community identity ([ADR-0012](decisions/ADR-0012-public-read-dog-profiles.md)); a person's sentence is not.

Rules validate **shape**, not truth: length limits, enum membership, type checks, size caps. They are tested hermetically against the Firebase emulator — `tools/rules_suite.js`, 75 checks in the standard gates ([Testing Strategy](../04-engineering/testing-strategy.md#firebase-security-rules)) — and audited as an M5 exit criterion.

## Privacy commitments

1. **Dogs are public; people are not.** A profile exposes at most a registrant's display name — never email, UID linkage lists, or activity ([ADR-0012](decisions/ADR-0012-public-read-dog-profiles.md)).
2. **EXIF (incl. GPS) is stripped client-side** from every uploaded image ([ADR-0014](decisions/ADR-0014-client-side-image-compression.md)).
3. **Location is coarse by construction:** geohash precision 5 (≈ 4.9 km) + free-text area label, optional, on dogs only. Scanner geohash sent to `/v1/analyze` is used for ranking and discarded. No location history exists for any person and no fine location for any dog.
4. **Scan history is private** to the scanner.
5. **Bystanders in photos:** capture guidance says fill the frame with the dog; matching uses the detector crop. Full photos are still stored — an accepted V1 limitation ([known-limitations](../07-tracking/known-limitations.md)); user-facing guidance is the mitigation.
6. **Safety disclaimer:** interaction advice is general guidance; the app states it plainly (S-11 links, first-run). Content rules: [Breed Knowledge Base](../03-ai/breed-knowledge-base.md).

## User-generated content (Paw Pack Chats)

Added by [ADR-0018](decisions/ADR-0018-paw-pack-chats-in-v1.md). Chat is the only place a user can publish free text that other users read, so it carries obligations nothing else in V1 does.

**The moderation floor — ships *with* the feature, never after it:**

| Control | V1 implementation |
|---|---|
| **Report** a message | Writes `reports/{reportId}`; write-only from clients (a reporter must not be able to enumerate reports). Maintainer triages by hand via Admin at pilot scale |
| **Block** a person | `users/{uid}/blocks/{blockedUid}`; a **client-side mute** — blocked authors' messages are filtered from the reader's view. It is not a relationship and creates no signal for the blocked user |
| **Delete own** message | Author-only; writes a `deletedAt` tombstone (body cleared, row retained so report trails survive deletion) |
| **Code of conduct** | Visible in-app, linked from every room; acceptance is implicit on first post |

Both stores require report + block for UGC; a chat surface without them is a rejection *and* a person with no recourse ([Principle 2](../01-product/product-principles.md#2-safety-before-delight)).

**Honest V1 limitations** (mirrored in [known-limitations](../07-tracking/known-limitations.md)):

- **No automated filtering** — no profanity, spam, or CSAM scanning. Moderation is one human reading reports. This does not survive scale; the [revisit triggers in ADR-0018](decisions/ADR-0018-paw-pack-chats-in-v1.md#reversibility) are the exit.
- **No age gating.** Nothing verifies a poster is an adult.
- **Display names are user-chosen and unverified** — impersonation is possible.
- **Messages are retained after account deletion** as tombstoned rows with `authorId` stripped (see below) — the *text* persists.
- **Users can post PII about themselves.** Room copy warns; nothing enforces.

## Data deletion

Account deletion (F-014), in order: delete user's `scans/*` docs + `scans/*.jpg` photos → delete `users/{uid}` (incl. `blocks/*`) → strip `registeredBy` from their dogs (attribution becomes "a neighbor") → **strip `authorId` + `authorName` from their chat messages (attribution becomes "a neighbor"; message body persists)** → delete the Auth record. Dogs and their photos persist: they are community identities, not user content — stated in the deletion confirmation copy.

**Chat deletion is deliberately partial and must be stated plainly in the deletion copy:** message *text* survives account deletion, de-attributed. Hard-deleting message bodies would tear holes in other people's conversations and destroy report trails; de-attribution is the compromise ([ADR-0018](decisions/ADR-0018-paw-pack-chats-in-v1.md)). A user who needs specific words gone uses delete-own *before* deleting their account, or asks the maintainer. This is a known limitation, not a solved problem. Orphaned-write races are tolerated and swept by hand at pilot scale (TD in [tech-debt](../07-tracking/tech-debt.md) if it recurs).

## Abuse cases considered (V1 answers)

| Abuse | V1 answer |
|---|---|
| Junk/prank registrations (not-a-dog, offensive names) | Quality gate blocks dog-less photos at registration; names ≤ 40 chars; no report button yet — pilot moderator (us) archives via Admin; report flow is a [future idea](../01-product/future-ideas.md) |
| Scraping public dog data | Accepted for V1 (it's public by design); no enumeration API is exposed by the app |
| Token replay from a modified app | Tokens are short-lived, per-user; rate limiting per uid at the service (`RATE_LIMITED`) caps damage |
| Oversized/malformed uploads | 4 MB cap + content-type checks in rules and service |
| Poisoning matches (registering someone's photo as a different dog) | Low incentive at pilot scale; duplicate-guard surfaces existing matches during registration; accepted residual risk (R-registry) |
| **Abuse/harassment in chat** | Report + block + delete-own + code of conduct ([above](#user-generated-content-paw-pack-chats)); maintainer triages `reports/` by hand. No automated filtering in V1 — the honest ceiling |
| **Chat spam / flooding** | Rules cap body at 1000 chars and require `authorId == uid`; per-uid client throttle. **No server-side rate limit** (no Cloud Functions — [ADR-0004](decisions/ADR-0004-firebase-backend.md)), so a modified client can flood a room. Accepted at pilot scale; mitigation is maintainer cleanup + the ADR-0018 revisit triggers |
| **PII/doxxing posted in chat** | Room copy warns; report flow removes; nothing prevents. Unverified display names mean impersonation is possible |
| **Enumerating reports to find reporters** | `reports/` is client **write-only** — no read rule exists at any uid |

## Secrets inventory

No secrets ship in the app (Firebase client config is not secret). Service-side: the service account (ambient on Cloud Run) and nothing else. Full table: [Environments & Secrets](../04-engineering/environments-and-secrets.md).
