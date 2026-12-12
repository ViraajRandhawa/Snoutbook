# Devlog 2026-12-09-026: Add and remove photos of a registered dog

> **Purpose:** Records development session 026 of 2026-12-09 (Snoutbook 26: an owner edits a registered dog's photos).
> **Class:** Permanent (append-only after session end) · **Status:** Active
> **Up:** [Devlog Index](README.md) · **Related:** [F-006](../../05-planning/features/F-006-dog-profile.md), [api-spec](../../02-architecture/api-spec.md)

| Field | Value |
|---|---|
| **Date** | 2026-12-09 |
| **Session objective** | Vortex: "I can't remove photos of a dog and add new photos for a dog I've already registered". Add both to the dog page, owner only, into `build/round7`. |
| **Time spent** | ~1 session (agent) |
| **Overall project progress** | Round 7 build in progress |
| **Confidence level** | Medium-high: server tests run locally (15 new); the Flutter tests are written but run only when CI is dispatched (no Flutter on berry) |

## Tasks completed

- **AI service:** `DELETE /v1/dogs/{dogId}/photos/{photoId}` (`app/api/dogs.py`, `app/admin/photo_eraser.py`). Registrant only (404-not-403). One Firestore transaction checks the minimum (`min_dog_photos`, 2) and refuses the key photo (409 `CONFLICT`, `detail.reason`), then deletes the doc; the Storage object and the vector go after it, best effort. Stub mode gets an in-memory eraser.
- **App:** `AiClient.deletePhoto` (409 becomes `PhotoKeptException` with its reason) and `DogRepository.deletePhoto`. `addBodyPhotos` now re-encodes off the UI isolate and indexes without waiting, as registration does.
- **Dog page gallery, owner only:** **Add photo** opens a sheet, *Take a photo* or *Choose from library* (up to 5 in all); the wizard's Apple Vision check flags a photo and asks "Add anyway". **Remove** asks first ("Remove this photo?"); at 2 photos it says the dog needs at least 2 and opens nothing. Removing the key photo makes the next inline photo the key (`setKeyPhoto`, which recuts the hero and map thumbnail on the phone), then deletes.
- **No rules change:** the client writes it needs were allowed already; the delete goes through the service.
- Tests: `ai-service/tests/test_delete_photo.py` (15); `ai_client_test.dart` (client and repository); `dog_profile_test.dart` "add and remove photos" (visitor sees neither, owner both, confirm and cancel, minimum, key photo, the service's refusal, camera and library, flagged photo, the cap of 5).

## Open

- **Deploy:** the AI service on berry (`deploy/berry/install.sh`) before a build with this ships; an older service answers the DELETE with 405, and the app says "That didn't save".
- **Supabase (feat/supabase):** needs an RPC like `delete_dog_photo(dog_id, photo_id)`: owner check, minimum 2, refuse the key photo, delete the row, its storage object and its embedding.
- `tests/test_area_picks.py::test_not_name_needs_a_scan_id` fails locally (400 vs 422) on the base commit too: a venv version difference, not this change.
