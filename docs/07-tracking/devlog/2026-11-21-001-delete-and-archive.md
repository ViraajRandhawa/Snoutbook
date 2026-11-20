# 2026-11-21 · Session 001: Delete for good, and Archive

> **Objective:** Round 3, Snoutbook 4, step 2. Replace round 2's 30-day Remove with Archive (hidden, kept, restore any time) and Delete for good (gone at once, no ghost matches).

**Outcome:** Branch `feat/delete-archive`, PR #27 into `build/round3`, merged with `build/round3` after #25. Nothing deployed, no Firestore writes, no TestFlight. Locally: ai-service pytest and mypy clean, `deploy/modal` tests pass; Flutter and the rules emulator are checked by CI. Snoutbook 7 already holds ADR-0029, so this is [ADR-0030](../../02-architecture/decisions/ADR-0030-delete-for-good-and-archive.md).

---

## What changed

- **AI service:** `DELETE /v1/dogs/{dogId}` (`app/api/dogs.py`). Registrant-only (404 otherwise), drops the dog's vectors (`remove_dog` when Snoutbook 7's pipeline has it, else `delete_photo` per photo), then erases with `app/admin/dog_purge.py`. The same routine runs in the daily Modal job, now `purge_deleted`, which only finishes deletes an open report held. A dog reported itself is marked `deleted` and its `registeredBy` moves to `deletedBy`. 7 route tests and the job's tests.
- **Rules:** an archived dog, its photos and its comments are readable only by its registrant; `deleted` reads as nothing; the collection-group comment read is limited to your own comments; restore has no time limit; a client can never write `deleted`. New rules-suite section "Archive and delete: who sees what".
- **App:** the owner's menu has Archive or Restore, and Delete for good in red. Delete asks for the dog's name and stays disabled until it matches (case and spaces ignored). My Dogs keeps an **Archive** at the bottom with Restore and the menu; swiping a row archives. `AiClient.deleteDog`, `DogRepository.deleteDog`; `getDog` reads permission-denied as not found. `Dog.purgeAt` is gone.
- **Tests:** the widget group "archive and delete a dog" (both dialogs at 1.5x), `AiClient.deleteDog` cases (200, 404, 500, no service).

## Left for others

- Snoutbook 6 (#26): `pinCache.forget(dogId)` after a delete, in whichever of our PRs lands second.
- Snoutbook 7: `remove_dog` on the pipeline; the route already prefers it.
- General, at deploy: the AI service (new route) and the Modal job (`purge_deleted` replaces `purge_archived`), then the rules.

## For the owner to check on the phone

- Archive a dog: it leaves the map and My Dogs' list, appears under Archive, and Undo works. A second account cannot open its link.
- Restore from the Archive, then from the dog's page.
- Delete for good: the button waits for the name; afterwards a scan of the same dog doesn't find it.
