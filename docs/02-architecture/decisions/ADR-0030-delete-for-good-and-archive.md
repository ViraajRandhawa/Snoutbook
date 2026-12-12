# ADR-0030: "Delete for good" happens at once through the AI service; Archive is kept until restored

> **Purpose:** Replaces round 2's 30-day Remove with two owner actions: Archive (hidden, kept, restore any time) and Delete for good (gone at once, nothing left that a scan or a link can reach).
> **Class:** Permanent · **Status:** Accepted
> **Up:** [ADR Index](README.md) · **Related:** [Data Model § dogs](../data-model.md#dogsdogid) · [API spec § DELETE /v1/dogs/{dogId}](../api-spec.md) · supersedes [ADR-0027](ADR-0027-archived-dog-purge.md) · amends [ADR-0012](ADR-0012-public-read-dog-profiles.md) · [ADR-0023](ADR-0023-dog-map-pins.md) (map pins)

## Decision

Round 3 (General's brief, 2026-11-20). The owner gets two actions, both on the dog's profile menu and in My Dogs.

1. **Archive.** `status: 'archived'` and `archivedAt` (server time), written by the app under the rules as before. An archived dog is **hidden from everyone but its registrant**: other people cannot read the dog, its photos or its comments (this amends [ADR-0012](ADR-0012-public-read-dog-profiles.md), whose public read now covers only active dogs). It is off the map (the pin is deleted, as in [ADR-0023](ADR-0023-dog-map-pins.md)) and out of scans. It stays in the owner's **Archive** at the bottom of My Dogs, **for ever**, and Restore works at any time: the 30-day limit and the purge job of ADR-0027 are gone. Restore does not put the dog back on the map; the owner turns that on again from the dog's page.
2. **Delete for good.** The owner confirms by typing the dog's name (`DELETE` when it has none). The app calls `DELETE /v1/dogs/{dogId}` on the AI service, because clients cannot hard-delete under `firestore.rules`. The route checks the caller is the registrant (404 otherwise, the BUG-009 rule), takes every vector of the dog out of the live index first, so a warm container can never offer it as a match again, and then erases through the Admin SDK: everything under `dogs/{dogId}` at any depth, the map pin, then the dog (`ai-service/app/admin/dog_purge.py`). Points the dog earned stop counting because its records go with it. A second call is a 404, which the app reads as "already gone".
3. **Reports still hold evidence** (kept from ADR-0027). A comment with an open report survives, and the dog becomes a tombstone `{status: 'deleted', deletedAt, purgeHeldAt}` that names nothing. An open report on the dog itself keeps its documents, but the dog is marked `deleted`, its pin goes at once, and `registeredBy` moves to `deletedBy`, so nobody, the former owner included, can read it. The daily Modal job, renamed `purge_deleted`, finds `status == 'deleted'` and finishes each one once its reports are handled. It is the only thing it does.
4. **Who can read what (rules).** A dog is readable if it is missing, active, or the reader is its `registeredBy`; the owner clause ignores status on purpose, so account deletion's `registeredBy == uid` query stays provable. Photos and comments follow their dog (`dogVisible`, one `get()`). The collection-group comment read is limited to the reader's own comments, or an archived dog's comments would leak through it. A client can never write `status: 'deleted'`.

## Consequences

- The app's `getDog` reads a permission-denied as "not found", which is what a stranger opening an archived dog's link sees.
- Deleting needs the AI service up. A cold start is retried as with indexing; if it still fails, the owner is told and nothing has changed.
- `PURGE_LIVE` keeps gating only the daily finisher. The route deletes live because the owner asked in so many words.
- The composite index `dogs (status, archivedAt)` from ADR-0027 is no longer used and can be dropped in a later index deploy.
- Archived dogs from before this change, including any past their old 30 days, simply stay archived and restorable.

## Alternatives considered

- **Keep the 30-day delay for Delete.** A delete that still shows the dog in scans for a month is what the owner asked to end ("no ghost matches").
- **Delete from the app with wider rules.** The app cannot reach the search index, and rules that allow a recursive client delete would also let a stolen session erase evidence under an open report.
- **Hide archived dogs only in the app.** Anyone with the link, or a direct query, could still read them; the rules have to say it.
