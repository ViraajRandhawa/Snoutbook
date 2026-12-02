# ADR-0040: An answer without the opt-in stops teaching at a fixed cutoff

> **Purpose:** Records what happens to "Yes, that's Fofo" answers from builds that show no opt-in, how their crops are kept, and the review fixes made with it.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [ADR-0036](ADR-0036-scan-confirmations.md) and [ADR-0039](ADR-0039-teaching-opt-in.md) (superseded in part, below) · [ADR-0038](ADR-0038-pick-the-dog.md) · [Data Model](../data-model.md#scanconfirmationsscanid) · [Modal deploy](../../../deploy/modal/DEPLOY.md)

## Context

Vortex, 2026-12-01: "yes" answers from older builds, which show no opt-in, stop teaching. Nothing already learned is undone. Dropping every answer without `trainingOk` from the gallery would undo it at the next restart, because the gallery is rebuilt from the stored answers.

## Decision

1. **The rule.** An approved "yes" is in the gallery only with `trainingOk: true`, or if it has no `pick` and was approved and learned before `PLAIN_ANSWERS_CUTOFF`. Times are the server's: `reviewedAt` (`createdAt` for an owner's own yes, which is approved when made; the rules fix it to the request time) and `learned.addedAt`. An answer with no learned vector is not eligible, whatever its time. A photo already in the gallery whose time is unknown stays. `may_learn` is the one test for every reader: start-up, rebuild, the listener and the transaction that writes `learned`. A re-embed for a new model keeps the photo's `addedAt`, so it stays on its side of the cutoff.
2. **The cutoff** is a constant set once, at deploy, in the service and in the expiry job (a test keeps them equal). Both scanners must run the new code by then.
3. **Training labels are stricter:** `trainingOk: true` only, learned photos of the old kind included.
4. **Crops.** Approving any answer without `trainingOk` must remove its crop (rules), as approving such a pick already did. An owner's own plain yes has no review, so the expiry job removes its crop (`cropRemovedAt`) when it was made at or after the cutoff and was not learned. No crop of a learned answer, or of one made before the cutoff, is removed.
5. **Superseded in part:** ADR-0036 § 4 for answers without a pick, and ADR-0039's closing paragraph ("Answers without a `pick` keep ADR-0036"). The review queue, meets and points of those answers are unchanged.

### Review fixes decided with it (PR #56)

- **A dog nobody owns is not offered by area** (`registeredBy` absent): the rules refuse a pick of it.
- **Expiry has its own app, `snoutbook-upkeep`,** every six hours, because the spend guard stops everything in `snoutbook-ai` and the privacy policy promises about a day. Receipts and `pendingMeets` go first, each with its own cap, so a backlog of confirmations cannot hold them back.
- **`pendingMeets/{uid}`** is deleted by that job after an hour, and its owner may delete it (account deletion).
- **`pick.topDogId` becomes null** when the dog it names is purged.
- **A `pick=1` receipt does not allow a plain answer:** a receipt with `area` needs a `pick`.
- **The crop of a pick is hashed at submission** and must equal the receipt's `cropSha256`, because the receipt is gone by the time anyone reviews it.

## Consequences

- **Deploy order:** rules, then both scanners and the upkeep app, then the app.
- An admin build from before the rules change keeps the crop when it approves, and the rules refuse that write: it shows "Couldn't save that." Reject still works, and an unreviewed answer is auto-rejected after 30 days.
- Un-learning the old photos, or removing their crops, is a separate decision. `ai-service/scripts/count_answers.py` counts them (read-only).
