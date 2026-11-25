# ADR-0037: Only the admin reviews other people's scan confirmations, and the owner never sees who confirmed

> **Purpose:** Records Vortex's ruling on the two points ADR-0036 left open: who reviews a non-owner's "yes", and whether a dog's owner may read `confirmerUid`.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [ADR-0036](ADR-0036-scan-confirmations.md) (amended here, not superseded: its reviewer setting, owner read and owner delete) · [Data Model](../data-model.md#scanconfirmationsscanid) · [Security](../security.md)

## Decision

Round 5c, 2026-11-25. Vortex's ruling, relayed by General: other people's scan confirmations are reviewed by Vortex only, not by the dog's owner, for now.

1. **The reviewer is the admin, hard-coded in the rules.** Only a user with the custom claim `admin == true` may move a confirmation from `pending` to `approved` or `rejected`. The `owner` and `both` settings are dropped, and the rules no longer read `config/confirmations`; the `config` collection is closed to clients again. A leftover `config/confirmations` document changes nothing. Bringing owner review back needs a new ADR. **The reviewer must check that the crop really shows this dog:** a pending "yes" approved more than 24 h after its scan has no receipt left, so the service skips its crop-hash check ([ADR-0036](ADR-0036-scan-confirmations.md) § 4), and the admin's look at the crop is the only safeguard left.
2. **Only the sender and the admin read a confirmation.** `allow read` is `confirmerUid == me || admin`. The owner of the dog reads no one else's confirmation of it, at any status, so `confirmerUid` never reaches the owner. This removes ADR-0036's "one field is not hidden" consequence: Firestore rules cannot hide one field, so the whole document is hidden instead.
3. **Only the sender and the admin delete a confirmation.** The owner's delete of other people's confirmations (ADR-0036 § 3, "Remove in Learned photos") goes, because the owner can no longer find them. An owner still removes their own learned photos: they are that confirmation's sender.
4. **Unchanged: what the model learns from.** The owner's own "yes" counts at once. Anyone else's "yes" counts only after the admin approves it. A "no" is never learned. The 20-a-day quota, the receipt checks, the 30-day auto-reject and the purge stay exactly as ADR-0036 has them.

## What changes for the app (Snoutbook 4)

- **Learned photos** on the dog page lists only the owner's own confirmations: `dogId == X, confirmerUid == me, answer == "yes", status == "approved"`. The composite index changes from `(dogId, ownerUid, answer, status)` to `(dogId, confirmerUid, answer, status)`. The query by `ownerUid` is now denied.
- **No owner review screen.** The `(ownerUid, answer, status, createdAt desc)` index is dropped. Admin review is unchanged: `status == "pending"`, newest first.
- The app no longer reads `config/confirmations`.
- Approved confirmations from other people still improve the dog's matching, but nothing in the app lists them to the owner. The Privacy Policy no longer needs to say the owner can see that an account confirmed a sighting.

## Consequences

- An owner cannot remove a learned photo someone else contributed. Only the admin can, and deleting the dog removes all of them. Vortex accepted this as part of "reviewed by Vortex only".
- All moderation load sits with one person. The 30-day auto-reject bounds the queue: nothing waits longer than a month.
- **Alternative kept for later:** owner review (ADR-0036's `owner`/`both`) would need the owner to read pending confirmations, and with them `confirmerUid`. Reopening it means a new ADR, and either a service-side copy without `confirmerUid` or accepting the exposure.
