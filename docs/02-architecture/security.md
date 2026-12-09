# Security & Privacy

> **Purpose:** Defines authentication, authorization, the trust boundary around the AI service, privacy commitments, and abuse handling for V1.
> **Class:** Stable · **Status:** Active
> **Up:** [Index](../INDEX.md) · **Related:** [Backend](backend.md) · [API Spec](api-spec.md) · [Data Model](data-model.md) · [ADR-0012](decisions/ADR-0012-public-read-dog-profiles.md)

Security posture for V1: **small attack surface over sophisticated defenses.** No custom auth, no tokens we mint ourselves, no admin UI.

> **Amended 2026-07-15 by [ADR-0018](decisions/ADR-0018-paw-pack-chats-in-v1.md), and again 2026-11-13 by [ADR-0021](decisions/ADR-0021-dog-comments-replace-chat.md):** V1 has one user-to-user surface: comments on dog profiles ([F-016](../05-planning/features/F-016-dog-comments.md)), which replaced the breed chat rooms. It exposes **people, in their own words, to each other**, so it is kept small by construction (no replies, no DMs, no user profiles, no counts) and carries a mandatory moderation floor. See [User-generated content](#user-generated-content-dog-comments).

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
| `dogs/{dogId}/photos/{photoId}` | public (a `draft` nobody before its dog exists, [ADR-0045](decisions/ADR-0045-early-photo-upload.md); Register deletes the strays and the app never lists one, [ADR-0046](decisions/ADR-0046-no-draft-under-a-public-dog.md)) | dog's registrant; a `draft` by its sender before the dog exists | registrant; a `draft` by its sender; in Register's batch, the registrant deletes a stray that is already gone; `embedding*`/`quality` client-write-denied |
| `scans/{scanId}` | owner | owner (scannedBy == uid) | owner |
| `breeds/{breedId}` | public | never | never |
| `dogs/{dogId}/comments/{commentId}` | signed-in | signed-in, `authorId == uid`, body 1–500 chars and not blank, `createdAt == request.time`, dog exists | **update:** author's tombstone only (body cleared, `deletedAt` stamped), or the account-deletion clear. **delete:** never |
| `{path=**}/comments/{commentId}` (collection group) | signed-in | — | — |
| `reports/{reportId}` | never from clients (write-only drop box; maintainer reads via Admin) | signed-in, `reporterId == uid`, `targetType` comment\|dog, dog exists, valid reason enum, snapshot ≤ 1000 chars, `expireAt` 351–365 days ahead (TTL deletes it) | never |
| `reportAlerts/{reportId}` | never from clients (closed by the catch-all) | never | never |
| `users/{uid}/blocks/{blockedUid}` | owner | owner | owner |
| `users/{uid}/private/consent` | owner | owner, once, `adultConfirmedAt == request.time` | owner (delete only) |
| Storage `dogs/**` | public (photos uploaded before 2026-11-16) | nobody: photos are inline in Firestore since then (sb23 S3) | nobody (Admin SDK only) |
| Storage `scans/**`, anything else | nobody | nobody | nobody |

Comment rules are **signed-in read, never public**, deliberately stricter than dogs. A dog is a community identity ([ADR-0012](decisions/ADR-0012-public-read-dog-profiles.md)); a person's sentence is not.

Rules validate **shape**, not truth: length limits, enum membership, type checks, size caps. They are tested hermetically against the Firebase emulator — `tools/rules_suite.js`, 75 checks in the standard gates ([Testing Strategy](../04-engineering/testing-strategy.md#firebase-security-rules)) — and audited as an M5 exit criterion.

## Privacy commitments

1. **Dogs are public; people are not.** A profile exposes at most a registrant's display name — never email, UID linkage lists, or activity ([ADR-0012](decisions/ADR-0012-public-read-dog-profiles.md)).
2. **EXIF (incl. GPS) is stripped client-side** from every uploaded image ([ADR-0014](decisions/ADR-0014-client-side-image-compression.md)).
3. **Location is coarse by construction:** geohash precision 5 (≈ 4.9 km) + free-text area label, optional, on dogs only. How a dog's place was found (`placeSource`, `placeConfidence`, and a geohash-5 `placeEvidence` when two clues disagreed) is judged on the phone; photo GPS and the phone's fix never leave it ([ADR-0047](decisions/ADR-0047-place-trust.md)). Scanner geohash sent to `/v1/analyze` is used to choose and rank dogs and is discarded. For a `pick=1` scan the service keeps `scanReceipts/{scanId}` (account id, up to 200 nearby dogs' ids and scores) for 24 h, readable by no client ([ADR-0038](decisions/ADR-0038-pick-the-dog.md)). Those ids roughly place the person, so it is bounded by its expiry (`expire_confirmations`, every six hours, in an app the spend guard does not stop) and no location history is built from it. The pick itself keeps counts, the picked dog and the model's guess. The one finer position is the dog map's pin ([ADR-0023](decisions/ADR-0023-dog-map-pins.md), precision from [ADR-0033](decisions/ADR-0033-centred-pin-area.md)): **the spot the dog's person chooses**, stored as a geohash-8 cell (≈ 38 × 19 m) and shown to others with a 100 m circle centred on it ([ADR-0048](decisions/ADR-0048-100m-circle.md)). A street dog's pin no longer expires since [ADR-0028](decisions/ADR-0028-dog-walk-and-lasting-pins.md). A pet is on the map only after its owner opts in past a warning that says a home pin lets people find the home, and the owner can pin a park instead. The rules reject anything finer than 8 characters (older builds' 7 for a street dog and 6 for a pet are still accepted), and the phone reduces the spot to the cell before anything is sent. Your own position on the map is drawn on the phone and never sent; the dog walk starts from it in memory and its Apple Maps link has no start point. Typing an area for a dog sends that text to the phone's geocoder (Apple or Google); the point it returns stays on the phone and only the cell is stored ([ADR-0026](decisions/ADR-0026-map-v2-picker-clusters.md)).
4. **Scan history is private** to the scanner.
5. **Bystanders in photos:** capture guidance says fill the frame with the dog; matching uses the detector crop. Full photos are still stored — an accepted V1 limitation ([known-limitations](../07-tracking/known-limitations.md)); user-facing guidance is the mitigation.
6. **Safety disclaimer:** interaction advice is general guidance; the app states it plainly (S-11 links, first-run). Content rules: [Breed Knowledge Base](../03-ai/breed-knowledge-base.md).

## User-generated content (dog comments)

Added by [ADR-0018](decisions/ADR-0018-paw-pack-chats-in-v1.md) for chat; since 2026-11-13 it covers comments on dog profiles ([ADR-0021](decisions/ADR-0021-dog-comments-replace-chat.md)). Comments, and the name and notes on a dog profile, are the only free text one user writes for others to read, so they carry obligations nothing else in V1 does. App Store guideline 1.2 sets the bar.

**The moderation floor — ships *with* the feature, never after it:**

| Control | V1 implementation |
|---|---|
| **Report** a comment or a dog profile | Writes `reports/{reportId}` with a reason and a snapshot of the text; write-only from clients. Maintainer triages by hand via Admin, daily while in review and live (Apple expects action within 24 h). The Modal job `report_alerts` emails reports@ within 30 min of each new report: reason, kind and ids only, never the snapshot or who is involved (`deploy/modal/report_alerts.py`) |
| **Block** a person | `users/{uid}/blocks/{blockedUid}`; a **client-side mute**: blocked people's comments are hidden from the reader. It is not a relationship and the blocked person is not told |
| **Delete own** comment | Author only; writes a `deletedAt` tombstone (body cleared, row kept so report trails survive) |
| **Word filter** | On the device, before sending: slurs and obvious abuse in English and Hindi/Hinglish, Latin and Devanagari script (`comment_filter.dart`). Whole words, plus a short list of strings no innocent word contains |
| **Comment rules** | Shown before a first comment; nothing posts until the person taps Agree. Includes the contact email |

**Honest V1 limitations** (mirrored in [known-limitations](../07-tracking/known-limitations.md)):

- **The filter is a speed bump.** It runs on the device, so a modified client skips it, and creative spelling gets past it. No spam or CSAM scanning. Moderation is one human reading reports; the [revisit triggers in ADR-0021](decisions/ADR-0021-dog-comments-replace-chat.md#reversibility) are the exit.
- **No age gating.** Nothing verifies a poster is an adult.
- **Display names are user-chosen and unverified**, so impersonation is possible.
- **Users can post personal details.** The rules say not to; nothing enforces it.

## Data deletion

Account deletion (F-014), in order: delete user's `scans/*` docs + `scans/*.jpg` photos → delete `users/{uid}` (incl. `blocks/*` and `private/consent`) → delete the map pins of their dogs and strip `registeredBy` from those dogs (first, best effort, `uploadedBy` from their photos; the upkeep job does the rest, [ADR-0043](decisions/ADR-0043-account-leftovers.md)), in the same batches (the rules refuse a de-attribution while a pin exists, [ADR-0023](decisions/ADR-0023-dog-map-pins.md)) (attribution becomes "a neighbor") → **clear their comments: body emptied, `authorId` `''`, `authorName` "a neighbor", tombstoned, including comments they had already deleted** → delete `pushTokens/{uid}` (the upkeep job deletes a gone account's tokens a day later if this fails; scan days expire after 8 days, [ADR-0044](decisions/ADR-0044-area-quiz-dog-board-push.md)) → delete the Auth record. Dogs and their photos persist: they are community identities, not user content. The deletion screen says both.

Comments are removed, not de-attributed as chat messages were: a comment under a dog has no conversation around it to leave holes in ([ADR-0021](decisions/ADR-0021-dog-comments-replace-chat.md)). The row stays as a tombstone so a report made earlier still points at something. An open report keeps its ids and `bodySnapshot`; that is evidence held only for the maintainer. A settled one loses those of a deleted account. Finding a person's comments across dogs needs the collection-group read rule and the `comments.authorId` index override; without either, deletion is denied for everyone.

## Abuse cases considered (V1 answers)

| Abuse | V1 answer |
|---|---|
| Junk/prank registrations (not-a-dog, offensive names) | Quality gate blocks dog-less photos at registration; names ≤ 40 chars; any signed-in user can report a dog profile (F-016); maintainer archives via Admin |
| Scraping public dog data | Accepted for V1 (it's public by design); no enumeration API is exposed by the app |
| Token replay from a modified app | Tokens are short-lived, per-user; rate limiting per uid at the service (`RATE_LIMITED`) caps damage |
| Oversized/malformed uploads | 4 MB cap + content-type checks in rules and service |
| Poisoning matches (registering someone's photo as a different dog) | Low incentive at pilot scale; duplicate-guard surfaces existing matches during registration; accepted residual risk (R-registry) |
| **Abuse/harassment in comments** | Report + block + delete-own + word filter + comment rules ([above](#user-generated-content-dog-comments)); maintainer triages `reports/` by hand |
| **Comment spam / flooding** | Rules cap a comment at 500 chars and require `authorId == uid`. **No server-side rate limit** (no Cloud Functions, [ADR-0004](decisions/ADR-0004-firebase-backend.md)), so a modified client can flood a dog. Accepted at pilot scale; maintainer cleanup and the ADR-0021 revisit triggers |
| **Personal details posted in a comment** | The rules say not to; report removes; nothing prevents. Unverified display names mean impersonation is possible |
| **Comments telling people a street dog is safe** | A rule says not to; "Unsafe advice about a dog" is a report reason; ADR-0021 revisit trigger (c) |
| **Enumerating reports to find reporters** | `reports/` is client **write-only** — no read rule exists at any uid |

## Secrets inventory

No secrets ship in the app (Firebase client config is not secret). Service-side: the service account (ambient on Cloud Run) and nothing else. Full table: [Environments & Secrets](../04-engineering/environments-and-secrets.md).
