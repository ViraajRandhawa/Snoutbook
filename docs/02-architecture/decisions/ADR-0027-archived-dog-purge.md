# ADR-0027: A dog removed by its owner is deleted for good 30 days later, by a daily job

> **Purpose:** Records the one exception to "no hard deletes of identities in V1": what is deleted when a removed dog's 30 days are up, what is kept for moderation, and how the job is kept safe.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [Data Model § dogs](../data-model.md#dogsdogid) · [Data Model § reports](../data-model.md#reportsreportid) · [ADR-0023](ADR-0023-dog-map-pins.md) (map pins) · [ADR-0024](ADR-0024-ai-on-modal-photos-inline.md) (the Modal app this runs in)

## Decision

Owner's ruling (2026-11-16): **"Remove dog" archives at once, and after 30 days the dog is deleted for good.** This supersedes the data model's "no hard deletes of identities in V1" for this case only. A dog archived any other way, or archived before `archivedAt` existed, is still never deleted.

1. **The clock.** The app writes `dogs.archivedAt` (server time) when the owner removes the dog, and clears it on restore. The rules let the owner restore for 30 days, and refuse any change to `archivedAt` while the dog stays archived, so the clock cannot be reset (Snoutbook 4, PR #19).
2. **The job.** `purge_archived`, a function in the Modal app `snoutbook-ai` (`deploy/modal/`), runs daily at 21:30 UTC (03:00 in India) on a quarter core. It uses the same Firebase secret as the service and the Admin SDK, because clients cannot delete dogs. It queries `dogs` where `status == 'archived'` and `archivedAt <= now − 30 days`, at most 50 dogs a run, and checks both conditions again on each document before touching it.
3. **What goes.** Everything under `dogs/{dogId}` at any depth: photos, nose prints, comments, and any subcollection added later. Then the map pin `mapPins/{dogId}`, and last the dog document. Deletes go in batches of 400, with the dog document last, so a run that fails partway leaves a dog that the next run finds again.
4. **What stays: open reports.** A comment with an **open report** is kept until the report is handled. An open report is one on `reports` whose `handledAt` is not set; the maintainer sets `handledAt` with the Admin SDK, and the client rules cannot write it. While a comment is held, everything else still goes, and the dog document is replaced by a **tombstone** `{status: 'archived', archivedAt, purgeHeldAt}`. The tombstone has no name, notes, photo or registrant, and the daily query still finds it. The run after the report is handled deletes the rest. An open report **on the dog itself** holds the whole dog unchanged, because the reported content may be the photo, which the report's text snapshot does not capture. Reports themselves are never touched: they are the moderation trail and expire after a year (TTL).
5. **Safety.** The deployed job is a **dry run** until `PURGE_LIVE` in `snoutbook_ai.py` is flipped in a reviewed commit, after a dry run's log has been read. Logs carry ids and counts only, never names, notes, comment text or photos. Tests run the job on an in-memory Firestore (`deploy/modal/test_purge_archived.py`, CI workflow `modal-jobs`).
6. **The AI index.** Nothing more is needed. The search index is rebuilt from the `photos` collection group whenever the service cold-starts. It scales to zero after 2 idle minutes, so a deleted dog's embeddings go within a day at most. Until then, a warm container can still return a deleted dog's id as a candidate. The dog lookup skips a missing dog, so it ranks without metadata, and the app shows "not found" if it is opened. `scans.candidates` keep the bare id, which is harmless.

## Consequences

- One new composite index: `dogs` (`status` ↑, `archivedAt` ↑), in `firestore.indexes.json`. It must be deployed before the job runs live, or the query fails with FailedPrecondition. In dry-run mode that failure is only a log line.
- The app must survive a tombstone opened by a direct link. `Dog.fromDoc` defaults every missing field ("Unnamed", archived), and archived dogs are already hidden from search and from "My dogs".
- The owner's copy ("photos and comments are deleted for good after 30 days") is true except for comments under an open report, and for a dog with an open report itself. The privacy policy's note on reports should say that a reported item can outlive its 30 days until the report is handled (for Snoutbook 5).
- The service account in `snoutbook-firebase` must be allowed to delete Firestore documents. It already writes them.

## Alternatives considered

- **A Firestore TTL on `archivedAt + 30 d`.** TTL deletes one document, not its subcollections, and cannot hold back reported comments.
- **Delete the comments as well and rely on the report's `bodySnapshot`.** The owner asked to keep reported comments until handled, and the snapshot is capped at 1000 characters.
- **Keep the whole dog while any comment is reported.** That would keep the photos and name the owner asked to have deleted, possibly for a year. The tombstone keeps only what moderation needs.
