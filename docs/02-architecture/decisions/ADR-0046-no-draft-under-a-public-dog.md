# ADR-0046: No draft photo is left under a public dog

> **Purpose:** Closes the gap in ADR-0045 where a draft photo under a registered dog could be read and listed.
> **Class:** Permanent · **Status:** Accepted · **Supersedes:** nothing (amends point 2 of [ADR-0045](ADR-0045-early-photo-upload.md))
> **Up:** [ADR Index](README.md) · **Related:** [ADR-0045](ADR-0045-early-photo-upload.md) · [Data Model](../data-model.md#dogsdogidphotosphotoid) · [Security](../security.md)

## Context

ADR-0045 point 2 says nobody can read a draft, because photo reads need the dog. That holds only until the dog exists. Once Register publishes the dog, `dogVisible(dogId)` lets anyone read every doc under `dogs/{dogId}/photos`, drafts included. A draft can still be there at that point: a photo that was removed or replaced in the wizard whose delete was lost on bad Wi-Fi, or a photo whose upload failed and was written again at Register under a new id. Until the upkeep job runs (up to 24 h), such a draft is public and could be listed on the profile. This was found in General's review of PR #65 (2026-12-05).

A rules-level check (`resource.data.draft != true` on read) is not used: a list query on the dog's photos cannot prove it without a `where`, so the profile's query would be refused.

## Decision

1. **Register deletes the strays in the dog's batch.** The upload queue remembers every draft id it wrote under the wizard's dog id until that draft's delete is confirmed. Register deletes each one that is not one of the dog's final photos, in the same batch that creates the dog (`DogDraft.strayDraftIds`). If Register retries because a draft is gone (`not-found`), it treats every draft id it had as a stray too.
2. **The rules allow that delete for nothing that is there.** A stray whose own delete did land is no longer there. Deleting it is allowed only when there is no document and only for the dog's registrant as of the batch (`resource == null && getAfter(dog).registeredBy == uid`), so the batch does not fail on it. An existing draft is still deleted only by its sender (`isOwnDraft`).
3. **Every app reader skips drafts.** `isDogPhoto()` in `dog_repository.dart` is the filter. `watchPhotos` (the profile and its gallery) uses it, and so must any later reader of `dogs/{id}/photos`. The thumbnails on the profile, the board, the map and the scan results come from the dog doc (`photoBase64`, `primaryPhotoId`, the pin's thumb) and from photos that have an embedding. Register sets those from the final photos only, and a draft never gets an embedding.
4. Anything still left over, for example a draft by someone else under a dog id they guessed, is hidden by point 3 and deleted by the upkeep job after a day (ADR-0045 point 6).

## Consequences

- A public dog shows only its own photos, even when the deletes in the wizard were lost.
- A Register batch holds at most five extra deletes, because the wizard keeps up to five photos and each change makes at most one stray.
- The rules suite covers this: the registrant's batch deletes a stray and a stray that is already gone, a stranger can't, and nothing is deleted under a dog id nobody registered.
