"""Who removes one photo of a registered dog (sb26, api-spec.md
``DELETE /v1/dogs/{dogId}/photos/{photoId}``): Firestore in real mode, an
in-memory dog in stub mode and tests.

The checks are one pure function, :func:`photo_to_delete`, so the rule is the
same in both and tested without Firestore:

- the photo must be one of the dog's gallery photos (``body``/``face``, not a
  draft, ADR-0045). Nose photos and drafts are not the owner's to remove here;
  to the caller they don't exist (404, as for a stranger's dog);
- the dog keeps at least ``minimum`` gallery photos (``kMinDogPhotos`` in the
  app, the number registration needs: 409 ``too_few_photos``);
- the key photo can't be removed (409 ``key_photo``): the dog's hero and map
  thumbnail are cut from it, on the phone. The app first makes another photo
  the key (``setKeyPhoto``, allowed by the rules), then removes this one. The
  key is ``primaryPhotoId`` when it names a gallery photo, else the oldest
  (how the profile shows dogs from before key photos).

The Firestore check and delete run in one transaction, so two removals at once
can't take a dog below the minimum together.
"""

from __future__ import annotations

import logging
from dataclasses import dataclass
from datetime import datetime
from typing import Any, Protocol

from app.errors import Conflict, NotFound

log = logging.getLogger(__name__)

#: Gallery photo types. ``nose`` photos (before 2026-11-13) never show.
GALLERY_TYPES = frozenset({"body", "face"})


@dataclass(frozen=True)
class PhotoRef:
    """What the check needs to know of one photo document."""

    photo_id: str
    type: str | None = "body"
    created_at: datetime | None = None
    draft: bool = False
    storage_path: str | None = None

    @property
    def in_gallery(self) -> bool:
        return self.type in GALLERY_TYPES and not self.draft


def photo_to_delete(
    photos: list[PhotoRef], primary_photo_id: str | None, photo_id: str, minimum: int
) -> PhotoRef:
    """The photo to remove, or raise ``NotFound`` / ``Conflict`` (see module doc)."""
    gallery = sorted(
        (p for p in photos if p.in_gallery),
        # Oldest first, like the app's `orderBy('createdAt')`; a photo whose
        # server timestamp hasn't landed counts as newest.
        key=lambda p: (p.created_at is None, p.created_at or datetime.min, p.photo_id),
    )
    target = next((p for p in gallery if p.photo_id == photo_id), None)
    if target is None:
        raise NotFound("No such photo.")
    if len(gallery) <= minimum:
        raise Conflict(
            f"A dog keeps at least {minimum} photos. Add one first.",
            detail={"reason": "too_few_photos", "minimum": minimum},
        )
    ids = {p.photo_id for p in gallery}
    key = primary_photo_id if primary_photo_id in ids else gallery[0].photo_id
    if photo_id == key:
        raise Conflict(
            "That's the key photo. Make another photo the key first.",
            detail={"reason": "key_photo"},
        )
    return target


class PhotoEraser(Protocol):
    def erase(self, dog_id: str, photo_id: str, minimum: int) -> None:
        """Check and remove the photo document and its Storage object."""
        ...


def _ref_from(doc_id: str, data: dict[str, Any]) -> PhotoRef:
    created = data.get("createdAt")
    path = data.get("storagePath")
    return PhotoRef(
        photo_id=doc_id,
        type=data.get("type") if isinstance(data.get("type"), str) else None,
        created_at=created if isinstance(created, datetime) else None,
        draft=data.get("draft") is True,
        storage_path=path if isinstance(path, str) and path else None,
    )


class FirestorePhotoEraser:
    """The Admin SDK app is already initialised by ``FirebaseAdminStore``."""

    def __init__(self) -> None:
        from firebase_admin import firestore, storage

        self._db = firestore.client()
        try:
            self._bucket = storage.bucket()
        except Exception:  # no bucket configured: photos are inline (ADR-0024)
            self._bucket = None

    def erase(self, dog_id: str, photo_id: str, minimum: int) -> None:
        from google.cloud import firestore as gcf

        dog_ref = self._db.collection("dogs").document(dog_id)
        photos_ref = dog_ref.collection("photos")

        @gcf.transactional
        def run(transaction: Any) -> PhotoRef:  # noqa: ANN401 — SDK Transaction
            dog = dog_ref.get(field_paths=["primaryPhotoId"], transaction=transaction)
            primary = (dog.to_dict() or {}).get("primaryPhotoId") if dog.exists else None
            refs = [
                _ref_from(snap.id, snap.to_dict() or {})
                for snap in photos_ref.select(["type", "createdAt", "draft", "storagePath"]).stream(
                    transaction=transaction
                )
            ]
            target = photo_to_delete(
                refs, primary if isinstance(primary, str) else None, photo_id, minimum
            )
            transaction.delete(photos_ref.document(photo_id))
            return target

        target = run(self._db.transaction())
        self._erase_blobs(dog_id, target)
        log.info("dog %s: photo %s removed by its owner", dog_id, photo_id)

    def _erase_blobs(self, dog_id: str, photo: PhotoRef) -> None:
        """A photo from before ADR-0024 may sit in Storage. Best effort, as in
        ``FirestoreDogEraser``: with the billing account closed every Storage
        call is a 403, and the photo is already gone from the dog."""
        if self._bucket is None:
            return
        paths = {f"dogs/{dog_id}/photos/{photo.photo_id}.jpg"}
        # Only an object inside this dog's own folder (BUG-009: never a path
        # a client wrote somewhere else).
        if photo.storage_path and photo.storage_path.startswith(f"dogs/{dog_id}/"):
            paths.add(photo.storage_path)
        for path in sorted(paths):
            try:
                blob = self._bucket.blob(path)
                if blob.exists():
                    blob.delete()
            except Exception as exc:  # noqa: BLE001 — logged, never fatal
                log.warning("dog %s: Storage cleanup skipped (%s)", dog_id, type(exc).__name__)


class InMemoryPhotoEraser:
    """Stub mode and tests: one in-memory dog per id. A dog it doesn't know
    (stub mode has no Firestore) answers as if its photo were removed."""

    def __init__(self) -> None:
        self.dogs: dict[str, tuple[str | None, list[PhotoRef]]] = {}
        self.erased: list[tuple[str, str]] = []

    def add_dog(self, dog_id: str, photos: list[PhotoRef], primary: str | None = None) -> None:
        self.dogs[dog_id] = (primary, list(photos))

    def erase(self, dog_id: str, photo_id: str, minimum: int) -> None:
        if dog_id in self.dogs:
            primary, photos = self.dogs[dog_id]
            photo_to_delete(photos, primary, photo_id, minimum)
            self.dogs[dog_id] = (primary, [p for p in photos if p.photo_id != photo_id])
        self.erased.append((dog_id, photo_id))
