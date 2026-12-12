# ADR-0036: A confirmed scan becomes a reference photo; anyone else's waits for review

> **Purpose:** Records how a "Yes, that's Fofo" after a scan is stored, who may approve it, how it reaches the index, and what the app needs from the scan response to ask the question. Contract for Snoutbook 4's app work.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [ADR-0035](ADR-0035-breed-gate-show-floor.md) (the rows a confirmation may name) · [ADR-0032](ADR-0032-ai-service-on-berry.md) (the listener that ingests) · [ADR-0029](ADR-0029-scan-area-breed-first.md) (archived dogs never match) · [ADR-0030](ADR-0030-delete-for-good-and-archive.md) (the purge path) · [ADR-0031](ADR-0031-pack-board.md) (meets, unchanged) · [Data Model](../data-model.md) · [API spec](../api-spec.md)

## Context

Round 5c, 2026-11-22. A dog is matched only against the few photos its owner registered, and the same dog scores about 0.73 against its own registrations (ADR-0035). Every scan someone confirms is another angle of that dog, and every answer, yes or no, is a labelled pair for re-calibrating the cut-offs.

Vortex's rulings (not reopened here):

- An owner's confirmation counts at once.
- Anyone else may confirm, but their confirmation is not used until it is reviewed. The reviewer is the admin, the owner, or both. That is one setting, never code, and the default is admin only.
- The Privacy Policy is reworded to cover this (Snoutbook 4).
- Purpose, in order: more reference angles per dog; labelled data for calibration; later, training data for a learned projection head (not this round).

The client is untrusted (security.md). A modified app could otherwise:

- confirm a dog the scan never offered;
- claim a score it never got;
- upload any picture as a "scan" of someone's dog.

So the rules check every confirmation against a record the service wrote at scan time, and the service checks that the crop is the one it cut.

## Decision

### 1. The scan receipt: `scanReceipts/{scanId}` (written by the service, no client access)

When `/v1/analyze` returns at least one candidate, the service writes a receipt with the Admin SDK before it answers. `scanId` is a random 20-character id.

| Field | Type | Meaning |
|---|---|---|
| `uid` | string | who scanned |
| `rows` | map dogId → `{score: number, rank: int, breedAgreement: number \| null}` | exactly the candidates the response returned |
| `breedTop3` | list of `{label: string, confidence: number}` | the scan's breed top-3, `[]` when the breed block was omitted |
| `pipelineVersion` | string | as in the response |
| `cropSha256` | string | hex SHA-256 of the JPEG bytes returned as `confirmation.crop` |
| `createdAt` | timestamp | server time |
| `expireAt` | timestamp | `createdAt` + 24 h; a TTL policy on this field deletes the receipt |

Firestore rules deny all client access (like `pendingMeets`). If the write fails or takes longer than 1.5 s, the response leaves out the `confirmation` block, and the app asks nothing. The scan itself never fails because of a receipt. A scan with no candidates ("No match") writes no receipt.

The receipt holds no image and no location, only the hash of the crop.

### 2. Scan response fields (`POST /v1/analyze`)

Two additions. Both are optional, so older apps ignore them:

```jsonc
{
  "match": {
    "band": "mid",
    "candidates": [
      // NEW per row: Σ min(p_scan, p_dog) over the top-3 lists (ADR-0035), 0..1;
      // absent when either side has no breed, or either side is Indie/mixed.
      {"dogId": "abc", "score": 0.74, "nearby": true, "breedAgreement": 0.81}
    ]
  },
  // NEW: present only when candidates is non-empty and the receipt was written.
  "confirmation": {
    "scanId": "Xc9…20 chars",
    "crop": "<base64 JPEG>"   // the service's own crop of the dog, long side ≤ 512 px, ≤ 140 KB
  }
}
```

The app stores `crop` exactly as received (decoded from base64 to bytes). Re-encoding it breaks the hash, and the service will not learn from it. For the "Same breed / Different breed" wording on the reviewer screen: `breedAgreement ≥ 0.25` is "same breed", below that is "breeds differ", and absent is "breed unknown". The cut-off is the breed gate's own `breed_gate_max_overlap`.

### 3. The confirmation: `scanConfirmations/{scanId}`

The document id is the `scanId`, so there is one confirmation per scan. The question is asked once per scan.

| Field | Type | Who sets it | Notes |
|---|---|---|---|
| `dogId` | string | client, on create | must be a key of the receipt's `rows` |
| `confirmerUid` | string | client, on create | `== request.auth.uid` and `== receipt.uid` |
| `ownerUid` | string | client, on create | `== dogs/{dogId}.registeredBy` |
| `answer` | `"yes"` \| `"no"` | client, on create | |
| `status` | `"approved"` \| `"pending"` \| `"rejected"` | client on create, reviewer after | see below |
| `crop` | bytes, ≤ 150 000 | client, on create | `"yes"` only; the `confirmation.crop` bytes; removed on reject |
| `scan` | map | client, on create | `{scanId, score, rank, breedAgreement, breedTop3, pipelineVersion}`, each equal to the receipt (`breedAgreement` is `null` when the row had none) |
| `createdAt` | timestamp | client, on create | `== request.time` |
| `reviewedBy` | string | reviewer | `== request.auth.uid`, or `"auto"` (30-day expiry, service) |
| `reviewedAt` | timestamp | reviewer | `== request.time` |
| `learned` | map | **service only** | `{vector: bytes (float32), modelId, addedAt}` or `{skipped: "duplicate" \| "crop_mismatch" \| "bad_image", modelId, at}` |

**Create** (the rules check all of this):

- The receipt exists, is the caller's (`receipt.uid`), and has not expired (`request.time < receipt.expireAt`).
- `dogId` is one of the receipt's rows, and the dog exists.
- `scan` equals the receipt.
- Allowed statuses:
  - **owner** (`confirmerUid == ownerUid`), `"yes"`: `status == "approved"` (counts at once).
  - **anyone else**, `"yes"`: `status == "pending"`, plus the daily quota below.
  - **anyone**, `"no"`: `status == "approved"` and no `crop`. A "no" is calibration data only; it never reaches the index and is never reviewed.
- No `reviewedBy`, `reviewedAt` or `learned` on create.

**Update.** Only a review: `pending` → `approved` or `rejected` by a reviewer. Only `status`, `reviewedBy` and `reviewedAt` change. On reject, the same write removes `crop`. `dogId`, `confirmerUid`, `ownerUid`, `answer`, `scan`, `createdAt` and `learned` never change, and `crop` may only be removed. Nothing else is ever updated by a client.

**Reviewer.** Read from `config/confirmations.reviewer`:

| Value | Who reviews |
|---|---|
| `"admin"`, or the doc or field missing | the admin |
| `"owner"` | the dog's owner (`ownerUid`) |
| `"both"` | the admin or the owner |

Admin means the custom claim `admin == true` (set by General on Vortex's uid). Any signed-in user may read `config/confirmations`, so the app knows whether to show an owner the review screen. No client writes it; General sets it in the console.

**Read:**

- the confirmer: their own, any status;
- the owner: `answer == "yes"` and `status == "approved"` on their dogs (Learned photos), plus `pending` ones when the reviewer setting includes the owner;
- the admin: everything.

**Delete:**

- the confirmer: their own;
- the owner: any on their dogs (Remove in Learned photos);
- the admin: any (moderation, even when reviewing is the owner's).

**Daily quota for pending.** `confirmQuota/{uid}` = `{day: int, count: int, last: string}`, where `day` is `request.time` in days since the epoch (UTC).

- Every `pending` create must be in the same batch as the quota write.
- That write sets `day` to today and `last` to the new confirmation's id. `count` becomes 1 on a new day, or the old count plus one. It must stay ≤ 20.
- The rules on each document check the other with `getAfter`/`existsAfter`.
- The owner may read and delete their own quota doc (account deletion).

**Guard against a wrong "yes".** A confirmation can only name a dog the scan actually returned: the rules refuse any other.

- This differs from the round brief, which said "an owner yes off the returned rows is stored pending for admin". The app only ever asks about a returned row, so nothing legitimate produces such a "yes". A receipt lets the rules refuse it outright instead of queueing it.
- The reviewer screen shows the crop next to the dog's photos, with `scan.score` and `scan.breedAgreement`.

### 4. The AI service: learning from approved "yes" crops (berry and Modal, same code)

- **Gallery.** The gallery's vectors gain a second kind of entry, keyed `c:<confirmationId>`, beside the registration photos. Archiving, restoring and deleting a dog therefore treat learned photos exactly like registered ones (ADR-0029/0030).
- **Embedding.** Every approved "yes" with no `learned` for the active model gets embedded by whichever process sees it first: the listener on berry, or a rebuild on either backend.
  1. It checks `sha256(crop) == receipt.cropSha256`. A missing receipt counts as a pass, because receipts expire after a day while a review may take longer. The hash is therefore checked at create time for owner approvals (the listener sees them within seconds), and for later approvals the reviewer is the check.
  2. If the crop is near-identical (cosine ≥ 0.97) to one of the dog's registered or learned photos, it writes `learned.skipped = "duplicate"`.
  3. Otherwise it writes `learned.vector`, in a transaction: the first writer wins and the second reads the vector.

  A rebuild never re-embeds a crop that already has a vector for its model.
- **Cap.** At most 20 learned photos per dog: the newest 20 by `createdAt`. The cap is applied when the gallery loads and on every add, so dropping the oldest needs no write and every process agrees.
- **Removal.** A learned vector leaves the index when its document is deleted, rejected or loses its vector, or when the dog is archived or deleted.
- **Logs.** Every add and skip is logged: `confirmation learned` or `confirmation skipped` with dogId, confirmationId and the reason. No image, and no uid.
- **`BREED_GATE`-style kill switch.** `LEARN_CONFIRMATIONS=off` (berry compose, Modal env) loads no learned photos and embeds nothing. Matching then runs on registrations alone.

### 5. Retention and purge

- **Rejected:** `crop` is deleted in the same write (reviewer), or by the service on auto-reject.
- **Pending:** auto-rejected after 30 days by the daily Modal job (`reviewedBy: "auto"`, `crop` removed).
- **Approved:** kept, as reference and future training data, until it is removed (Learned photos), the dog is deleted, or the confirmer's or the owner's account is deleted.
- **Dog deleted:** `erase_dog` (ADR-0030; the route and the daily job) deletes every `scanConfirmations` doc with that `dogId`.
- **Account deleted (app, F-014):** deletes the person's own confirmations (`confirmerUid == uid`) and `confirmQuota/{uid}`. Their dogs' confirmations go with the dogs.
- **Receipts:** gone after 24 h (TTL).

### 6. What the app does (Snoutbook 4; for reference)

- **Ask.**
  - After a scan with a `confirmation` block, the top row gets "Is this <name>? Yes / No". It is asked once per scan, and never on "No match".
  - **Yes, own dog:** create `approved` with `crop`.
  - **Yes, someone else's dog:** batch the `pending` create (with `crop`) and the `confirmQuota` write.
  - **No:** create `approved` with `answer: "no"` and no crop.
  - A denied create means the receipt has expired or the quota is used up. The app says "Couldn't save that" and nothing else.
- **Sightings to review:**
  - admin: `status == "pending"`, newest first;
  - owner, when the setting allows: `ownerUid == me, answer == "yes", status == "pending"`.
- **Learned photos** on the dog page: `dogId == X, ownerUid == me, answer == "yes", status == "approved"`, with Remove (delete).
- **First-time note:** what a confirmation does.
- **Never shown:** the app shows nothing about who confirmed. `confirmerUid` is readable by the owner (rules cannot hide one field), so it must never reach the UI.

Composite indexes for these queries are in `firestore.indexes.json`.

## Consequences

- **Each scan with candidates costs one extra Firestore write** (the receipt) and about 100 ms. That is well inside the free tier's 20 000 writes a day. The TTL delete is free.
- **The response grows by the crop**, about 40–90 KB of base64, and only when there are rows to confirm.
- **A tampered app cannot:** confirm an unoffered dog, claim another score, or make a stranger's confirmation count without review. The owner's own "yes" is trusted (Vortex's ruling), but it is limited to a dog the scan returned, and its crop must be the service's.
- **One field is not hidden.** The owner can read the confirmer's uid on their dogs' confirmations, and with it the confirmer's display name, which any signed-in user can read. Firestore rules cannot hide one field. Moving `confirmerUid` to a private subdocument would make the review rules unreadable, so this is accepted and the app must not show it.
- **Rules deploy and settings.** General deploys the rules, the indexes and the `scanReceipts.expireAt` TTL policy to dev2, and sets the admin claim. Until then, the confirmation create is denied and the app shows nothing new.

## Alternatives considered

- **Confirm through the service** (`POST /v1/confirmations`, the service keeping the crop in memory).
  - Rejected. berry and Modal are separate processes and Modal's containers come and go, so a crop held in memory is lost.
  - The design also wants the rules, not code, to decide owner versus reviewer.
- **Let the app cut its own crop from its box.**
  - Rejected. Nothing could tell a real scan crop from any uploaded picture.
- **Keep the scan's query vector in the receipt** instead of a hash.
  - Rejected. It keeps biometric-like data for every scan; a hash keeps nothing.
- **Store an off-list owner "yes" as pending for the admin** (the brief).
  - Replaced by refusing it, for the reason in § 3.
