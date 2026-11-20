"""Who carries out "Delete for good" (ADR-0030): Firestore in real mode, a
recorder in stub mode and tests. The routine itself is ``dog_purge.erase_dog``,
shared with the daily Modal job."""

from __future__ import annotations

import logging
from typing import Protocol

from app.admin.dog_purge import DogOutcome, erase_dog

log = logging.getLogger(__name__)


class DogEraser(Protocol):
    def photo_ids(self, dog_id: str) -> list[str]:
        """Ids of the dog's photos, for taking them out of the search index."""
        ...

    def erase(self, dog_id: str) -> DogOutcome:
        """Delete the dog and everything that belongs to it."""
        ...


class FirestoreDogEraser:
    """The Admin SDK app is already initialised by ``FirebaseAdminStore``."""

    def __init__(self) -> None:
        from firebase_admin import firestore, storage

        self._db = firestore.client()
        try:
            self._bucket = storage.bucket()
        except Exception:  # no bucket configured: photos are inline (ADR-0024)
            self._bucket = None

    def photo_ids(self, dog_id: str) -> list[str]:
        photos = self._db.collection("dogs").document(dog_id).collection("photos")
        # list_documents reads names only, never the inline photo bytes.
        return [ref.id for ref in photos.list_documents()]

    def erase(self, dog_id: str) -> DogOutcome:
        outcome = erase_dog(self._db, dog_id)
        self._erase_blobs(dog_id)
        log.info(outcome.line(dry_run=False))
        return outcome

    def _erase_blobs(self, dog_id: str) -> None:
        """Photos from before ADR-0024 may still sit in Storage. Best effort:
        with the billing account closed every Storage call is a 403, and the
        Firestore delete has already made the dog unreachable."""
        if self._bucket is None:
            return
        try:
            for blob in self._bucket.list_blobs(prefix=f"dogs/{dog_id}/"):
                blob.delete()
        except Exception as exc:  # noqa: BLE001 — logged, never fatal
            log.warning("dog %s: Storage cleanup skipped (%s)", dog_id, type(exc).__name__)


class RecordingDogEraser:
    """Stub mode and tests: remembers what it was asked to erase."""

    def __init__(self, photos: dict[str, list[str]] | None = None) -> None:
        self.photos = photos or {}
        self.erased: list[str] = []

    def photo_ids(self, dog_id: str) -> list[str]:
        return list(self.photos.get(dog_id, []))

    def erase(self, dog_id: str) -> DogOutcome:
        self.erased.append(dog_id)
        self.photos.pop(dog_id, None)
        return DogOutcome(dog_id)
