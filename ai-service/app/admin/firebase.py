"""Firebase-backed AdminStore — the production persistence door (F007-T4).

Uses the server-side Admin SDK: it bypasses security rules, so it is the only
component allowed to write ``embedding`` / ``quality`` (photo docs) and
``breedEstimate`` (dog docs) — exactly the fields the Data Model reserves for the
AI service. firebase_admin is imported lazily inside ``__init__`` so the module
imports without the package (stub mode / tests never touch it). Credentials come
from GOOGLE_APPLICATION_CREDENTIALS locally, ambient identity on Cloud Run.

Exercised at deploy against real Firestore/Storage (needs credentials); the
in-memory store is the offline equivalent used by the smoke test and unit tests.
"""

from __future__ import annotations

import logging
from collections.abc import Callable, Iterable
from typing import TYPE_CHECKING, Any

from app.api.schemas import Quality
from app.config import Settings
from app.errors import NotFound
from app.pipeline.ranking import BreedGuess, DogMeta
from app.search.sync import DogChange, PhotoChange, SyncStats

logger = logging.getLogger(__name__)

if TYPE_CHECKING:
    from app.admin.store import AdminStore


class FirebaseAdminStore:
    """Concrete AdminStore over Firebase Storage + Firestore (Admin SDK)."""

    def __init__(self, settings: Settings) -> None:
        import firebase_admin
        from firebase_admin import firestore, storage

        if not firebase_admin._apps:
            firebase_admin.initialize_app(
                options={
                    "projectId": settings.firebase_project_id,
                    "storageBucket": settings.firebase_storage_bucket,
                }
            )
        self._firestore = firestore
        self._db = firestore.client()
        self._bucket = storage.bucket()

    def fetch_image(self, storage_path: str) -> bytes:
        # Inline first (TD-BETA-PHOTO, back 2026-11-16): with the Google billing
        # account closed every Storage call is a 403, so new photos live as
        # base64 `inlineData` on the photo doc. The canonical path names that
        # doc, so read it there before trying the bucket.
        inline = self._inline_image(storage_path)
        if inline is not None:
            return inline
        blob = self._bucket.blob(storage_path)
        if not blob.exists():
            raise NotFound(f"No image at {storage_path}")
        return blob.download_as_bytes()

    def _inline_image(self, storage_path: str) -> bytes | None:
        """Decoded ``inlineData`` of the photo doc a canonical path names, or None."""
        import base64

        parts = storage_path.split("/")
        if len(parts) != 4 or parts[0] != "dogs" or parts[2] != "photos":
            return None
        photo_id = parts[3].removesuffix(".jpg")
        snap = (
            self._db.collection("dogs")
            .document(parts[1])
            .collection("photos")
            .document(photo_id)
            .get()
        )
        inline = (snap.to_dict() or {}).get("inlineData") if snap.exists else None
        if not isinstance(inline, str) or not inline:
            return None
        try:
            return base64.b64decode(inline, validate=True)
        except (ValueError, TypeError):
            return None

    def write_photo_embedding(
        self,
        dog_id: str,
        photo_id: str,
        *,
        embedding: list[float],
        embedding_model_id: str,
        quality: Quality,
    ) -> None:
        ref = self._db.collection("dogs").document(dog_id).collection("photos").document(photo_id)
        ref.set(
            {
                "embedding": embedding,
                "embeddingModelId": embedding_model_id,
                "quality": quality.model_dump(by_alias=True),
            },
            merge=True,
        )

    def get_dog_registrant(self, dog_id: str) -> str | None:
        """The uid that registered this dog, or None if the dog doesn't exist.

        The authorization primitive for the index routes (BUG-009). Deliberately
        returns None rather than raising for a missing dog: the caller turns both
        "no such dog" and "not your dog" into the same 404, so the endpoint can't
        be used to enumerate which dog ids exist.
        """
        snap = self._db.collection("dogs").document(dog_id).get()
        if not snap.exists:
            return None
        registrant = (snap.to_dict() or {}).get("registeredBy")
        return registrant if isinstance(registrant, str) and registrant else None

    def has_other_indexed_photo(self, dog_id: str, photo_id: str) -> bool:
        photos = self._db.collection("dogs").document(dog_id).collection("photos").stream()
        return any(doc.id != photo_id and doc.to_dict().get("embedding") for doc in photos)

    def write_dog_breed_estimate(self, dog_id: str, breed_estimate: dict[str, Any]) -> None:
        self._db.collection("dogs").document(dog_id).set(
            {"breedEstimate": breed_estimate, "updatedAt": self._firestore.SERVER_TIMESTAMP},
            merge=True,
        )

    def iter_active_embeddings(
        self, embedding_model_id: str
    ) -> Iterable[tuple[str, str, list[float]]]:
        from google.cloud.firestore_v1 import FieldFilter

        query = self._db.collection_group("photos").where(
            filter=FieldFilter("embeddingModelId", "==", embedding_model_id)
        )
        for doc in query.stream():
            data = doc.to_dict()
            embedding = data.get("embedding")
            if not embedding:
                continue
            # dogs/{dogId}/photos/{photoId}: parent.parent is the dog document.
            dog_id = doc.reference.parent.parent.id
            yield doc.id, dog_id, embedding

    def iter_indexable_photos(self) -> Iterable[tuple[str, str, bytes | None]]:
        """Every body/face photo as ``(dogId, photoId, image_bytes | None)``.

        The backfill source, and the safety net the whole project leans on
        (dashboard, TD-BETA-PHOTO, ``AiClient.indexPhoto``'s doc comment all
        name it). It used to yield a ``storagePath`` and **silently skip** any
        photo that didn't have one — which is every photo registered before the
        Storage migration, i.e. an entire real dog that could never be found by
        any scan, at any threshold, with no surface anywhere reporting it
        (BUG-011).

        Now it resolves the bytes itself from whichever of the two forms a photo
        doc carries, and yields ``None`` for a photo it genuinely cannot read so
        the caller can *count and report* it instead of losing it.
        """
        import base64

        from google.cloud.firestore_v1 import FieldFilter

        query = self._db.collection_group("photos").where(
            filter=FieldFilter("type", "in", ["body", "face"])
        )
        for doc in query.stream():
            data = doc.to_dict() or {}
            dog_id = doc.reference.parent.parent.id
            storage_path = data.get("storagePath")
            inline = data.get("inlineData")
            payload: bytes | None = None
            if storage_path:
                try:
                    payload = self.fetch_image(storage_path)
                except NotFound:
                    payload = None
            elif isinstance(inline, str) and inline:
                # Legacy (TD-BETA-PHOTO) inline base64. Decoding it here is what
                # lets those dogs become searchable without a data migration.
                try:
                    payload = base64.b64decode(inline, validate=True)
                except (ValueError, TypeError):
                    payload = None
            yield dog_id, doc.id, payload

    def get_dog_meta(self, dog_ids: list[str]) -> dict[str, DogMeta]:
        result: dict[str, DogMeta] = {}
        refs = [self._db.collection("dogs").document(dog_id) for dog_id in dog_ids]
        # One batched round trip instead of one get() per dog.
        for snap in self._db.get_all(refs) if refs else []:
            if snap.exists:
                result[snap.id] = dog_meta_from_doc(snap.to_dict() or {})
        return result

    def iter_dog_meta(self) -> Iterable[tuple[str, DogMeta]]:
        query = self._db.collection("dogs").select(list(_META_FIELDS))
        for snap in query.stream():
            yield snap.id, dog_meta_from_doc(snap.to_dict() or {})

    def watch_index(
        self,
        embedding_model_id: str,
        *,
        on_photos: Callable[[list[PhotoChange]], None],
        on_dogs: Callable[[list[DogChange]], None],
        stats: SyncStats | None = None,
    ) -> _FirestoreWatch:
        """Listen to the active model's photo embeddings and to the dog documents
        (ADR-0032), calling back with plain change records.

        The first snapshot of each listener delivers every matching document, a
        full read; so does every reconnect. ``stats`` counts both.
        A listen cannot take a field mask, so the dog listener downloads whole
        dog documents (small) and the photo one whole photo documents.
        """
        from google.cloud.firestore_v1 import FieldFilter

        photos_query = self._db.collection_group("photos").where(
            filter=FieldFilter("embeddingModelId", "==", embedding_model_id)
        )
        return _FirestoreWatch(
            photos=photos_query.on_snapshot(
                _snapshot_callback("photos", _photo_change, on_photos, stats)
            ),
            dogs=self._db.collection("dogs").on_snapshot(
                _snapshot_callback("dogs", _dog_change, on_dogs, stats)
            ),
        )


_META_FIELDS = ("status", "archivedAt", "approxLocation", "breedLabel", "breedEstimate")


def dog_meta_from_doc(data: dict[str, Any]) -> DogMeta:
    """Ranking meta from a dog document. ``status`` other than ``active`` (today
    ``archived``) means the dog is never a match; a missing one predates the field.
    An ``archivedAt`` also means archived, whatever ``status`` says: the app
    writes both and restore clears both, so a document with only the stamp was
    archived by hand (2026-11-21, two dev2 dogs stayed in search that way)."""
    geohash = (data.get("approxLocation") or {}).get("geohash")
    status = data.get("status")
    estimate = data.get("breedEstimate") or {}
    return DogMeta(
        breed_top=_breed_signal(data),
        geohash=geohash if isinstance(geohash, str) and geohash else None,
        active=(status is None or status == "active") and data.get("archivedAt") is None,
        indie_or_mix=not data.get("breedLabel") and bool(estimate.get("indieOrMix")),
    )


def _breed_signal(dog: dict[str, Any]) -> list[BreedGuess]:
    """The breed list a scan re-ranks against, best source first.

    A registrant who confirmed or corrected the estimate at registration
    (``breedLabel``) outranks the classifier's own guess: they were standing in
    front of the dog and the model was not. It carries confidence 1.0 because it
    is an assertion rather than a probability — ``breed_agreement`` takes the
    ``min`` of the two sides, so the *scan's* uncertainty still bounds the whole
    signal, and a confident human label can never inflate agreement beyond what
    the scan itself supports.

    Falls back to the AI's stored ``breedEstimate`` for every dog registered
    before the field existed, or whose registrant left the suggestion alone
    without confirming it.
    """
    declared = dog.get("breedLabel")
    if isinstance(declared, str) and declared:
        return [BreedGuess(declared, 1.0)]
    estimate = dog.get("breedEstimate") or {}
    return [
        BreedGuess(g["label"], g["confidence"])
        for g in estimate.get("top", [])
        if isinstance(g, dict) and "label" in g and "confidence" in g
    ]


# Structural check: FirebaseAdminStore must satisfy the AdminStore protocol.
if TYPE_CHECKING:
    _: type[AdminStore] = FirebaseAdminStore


class _FirestoreWatch:
    """The two Firestore listeners as one handle. The client closes a listener
    for good on an error it cannot recover from and has no error callback, so
    ``alive`` reads its ``_closed`` flag (google-cloud-firestore ``watch.py``)."""

    def __init__(self, photos: Any, dogs: Any) -> None:  # noqa: ANN401 — SDK Watch objects
        self._watches = (photos, dogs)

    def alive(self) -> bool:
        return not any(getattr(w, "_closed", False) for w in self._watches)

    def close(self) -> None:
        for w in self._watches:
            try:
                w.unsubscribe()
            except Exception:  # already closed
                logger.debug("listener already closed", exc_info=True)


def _photo_change(change: Any) -> PhotoChange:  # noqa: ANN401 — SDK DocumentChange
    doc = change.document
    dog_id = doc.reference.parent.parent.id
    if change.type.name == "REMOVED":
        return PhotoChange(doc.id, dog_id, None)
    embedding = (doc.to_dict() or {}).get("embedding")
    return PhotoChange(doc.id, dog_id, list(embedding) if embedding else None)


def _dog_change(change: Any) -> DogChange:  # noqa: ANN401 — SDK DocumentChange
    doc = change.document
    if change.type.name == "REMOVED":
        return DogChange(doc.id, None)
    return DogChange(doc.id, dog_meta_from_doc(doc.to_dict() or {}))


def _snapshot_callback(
    name: str,
    convert: Callable[[Any], Any],
    apply: Callable[[list[Any]], None],
    stats: SyncStats | None,
) -> Callable[[Any, Any, Any], None]:
    first = True

    def callback(docs: Any, changes: Any, read_time: Any) -> None:  # noqa: ANN401 — SDK types
        nonlocal first
        # Runs on the client's own thread: an exception here would end the
        # listener silently, so log it and keep listening.
        try:
            if stats is not None:
                if first:
                    stats.record_initial_snapshot()
                stats.record_snapshot(len(changes))
            if first:
                logger.info(
                    "index listener first snapshot", extra={"listener": name, "docs": len(docs)}
                )
                first = False
            if changes:
                apply([convert(c) for c in changes])
        except Exception:
            logger.exception("index listener callback failed", extra={"listener": name})

    return callback
