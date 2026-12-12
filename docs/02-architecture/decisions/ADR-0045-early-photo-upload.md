# ADR-0045: Registration photos are sent as they are picked

> **Purpose:** Records how a registration's photos reach the server while the person is still filling in the form, and what happens to the ones nobody registers.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [ADR-0024](ADR-0024-ai-on-modal-photos-inline.md) (TD-BETA-PHOTO) · [ADR-0043](ADR-0043-account-leftovers.md) · [Data Model](../data-model.md#dogsdogidphotosphotoid) · [Security](../security.md)

## Context

Vortex, 2026-12-05: "when I put up a photo of a dog for registration it should start uploading to the servers as soon as I upload the image and while I'm still naming and categorizing the dogs. It shouldn't wait till I hit register because then it's really slow to wait on bad wifi."

Register wrote every photo at the end: the dog and the first photo in one batch, then the rest one by one, each up to 900 KB of base64 on the photo doc. Photos do not go to Cloud Storage: billing is closed and every Storage call is a 403 (TD-BETA-PHOTO). Early upload therefore has to write Firestore documents, and they must exist before the dog does.

## Decision

1. **A photo is written the moment it is picked, as a draft photo doc** under the dog id the wizard made for itself: `dogs/{dogId}/photos/{photoId}` with `type: body`, `uploadedBy`, `inlineData` (the same re-encoding as before), `createdAt` and `draft: true`. The id is made on the phone, so a retry writes the same document.
2. **Nobody can read a draft.** Photo reads need the dog (`dogVisible`), and a draft can only be created, or written again, while the dog does not exist. The AI service skips drafts in the index route and the backfill: a draft is never indexed and never training data.
3. **Register publishes, it doesn't upload.** It waits only for photos still on their way, then one batch creates the dog and, for each draft, deletes `draft` (and sets `crop`). The rules allow that update only to the draft's sender, and only when the dog exists after the batch with them as registrant. A photo that never reached the server is written as before. A retry after a lost reply finds the dog (`getDog`), so no dog or photo is written twice.
4. **The app's queue** (`PhotoUploadQueue`): Firestore keeps unsent writes through bad Wi-Fi, the background and restarts; the queue retries a refused write after 2, 4, 8, 16 s (five tries), and gives up at once on a failure while Register waits. Each photo shows a quiet mark: spinner, tick, or "will upload when you register".
5. **Removing or replacing a photo deletes its draft. Leaving the wizard deletes all of them**, unless a Register was tried and the dog exists (or the app cannot tell): those it leaves alone.
6. **The upkeep job deletes every draft older than 24 hours** (`deploy/modal/draft_photos.py`, live from the start, 400 a run), including a leftover draft under a dog that was registered: that is a photo that was removed, never one of the dog's. Its query needs the `photos.draft` collection-group index.
7. **The rules** let only the signed-in sender create, rewrite or delete their own draft; the keys are exact, `inlineData` 1–900,000 characters, `type` body only, `createdAt` the request time.

## Consequences

- On bad Wi-Fi, Register's wait is the dog's own batch plus whatever photos were still sending.
- A draft costs one Firestore write per try and is invisible for up to a day if the app was killed. A person can fill the store with drafts no faster than with dogs before.
- An older app build is unaffected; a new build against the old rules gets "permission denied" on every draft and falls back to writing at Register, so the rules may be deployed before or after the app (before is better).
- The photo gallery orders by `createdAt`, which is now the time a photo was picked.
