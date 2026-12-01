# ADR-0043: What a deleted account leaves behind

> **Purpose:** Records what happens to `uploadedBy` on photos and to reports after an account is deleted.
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [ADR-0027](ADR-0027-archived-dog-purge.md) · [ADR-0030](ADR-0030-delete-for-good-and-archive.md) · [Data Model](../data-model.md#deletion-semantics) · [Security](../security.md#data-deletion)

## Context

Policy 13.3 says nothing in a dog record links it to the deleted account, but `dogs/*/photos/*.uploadedBy` kept the uid, readable by anyone. Reports kept `reporterId`, `authorId` and `bodySnapshot`; the year in policy 12.1 relied on a TTL policy Firestore refuses while billing is off. General, 2026-12-02, while the owner is away: fix both on the branch.

## Decision

1. **`uploadedBy` becomes `''`.** Only the photo rules at create read it; update and delete rights come from the dog's `registeredBy`, so an empty value grants nothing, and every app build parses it. A new rule lets an uploader set their own to `''` and change nothing else.
2. **The app clears it before de-attributing the dogs, best effort, 20 seconds.** A photo document may hold 900 KB, and older rules refuse the write; neither may keep an account from being deleted.
3. **The upkeep job finishes it** (`deploy/modal/account_leftovers.py`): photos of dogs with `registeredBy == ''`, then `photosUnlinked: true` on the dog. This also covers older builds and accounts already deleted. A dog held by an open report (`deleted`) is left alone.
4. **An open report keeps everything.** Once settled for a day, it loses the ids of accounts that are gone, and `bodySnapshot` if its author is. "Gone" means no `users/{uid}`: the service account is Firestore-only. A settled report of an account whose profile was never written would lose its id early, which does no harm.
5. **A report 358 days old is deleted, open or not** (12.1). If it held a dog, the owner's "Delete for good" is then finished by `purge_deleted`. Supersedes "reports are never deleted" in the data model.
6. **Dry run until its counts have been read** (`ACCOUNT_LEFTOVERS_LIVE`), caps per run, idempotent writes; a settled report is written only if unchanged since it was read.

## Consequences

- Policy 13.2 (reports) and 13.3 are true only once the job is live.
- Stays: the uid in other people's block lists (their private list; the rules let nobody else in), and `ownerUid` on plain "no" answers about the dog.
- A report nobody handled in a year is deleted unhandled; the run's line counts them.
