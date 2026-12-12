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
from app.pipeline.confirmations import ConfirmationRecord, learned_stamp, may_learn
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
        data = (snap.to_dict() or {}) if snap.exists else {}
        if data.get("draft"):
            # A photo sent while its wizard was open (ADR-0045): not a dog's
            # photo until registered, and never indexed before.
            raise NotFound(f"Draft photo at {storage_path}")
        inline = data.get("inlineData")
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
            if data.get("draft"):
                # Sent before its dog was registered (ADR-0045), maybe never
                # registered at all: never indexed, never training data.
                continue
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

    def _pet_pins(self) -> Any:  # noqa: ANN401 — SDK Query
        from google.cloud.firestore_v1 import FieldFilter

        return self._db.collection("mapPins").where(filter=FieldFilter("kind", "==", "pet"))

    def iter_pinned_pets(self) -> Iterable[str]:
        """Pets whose "Show on map" is on (ADR-0038): ids only, no place."""
        for snap in self._pet_pins().select(["kind"]).stream():
            yield snap.id

    # -- scan confirmations (ADR-0036) ----------------------------------------

    def write_scan_receipt(
        self, scan_id: str, receipt: dict[str, Any], *, timeout: float, ttl_hours: int
    ) -> None:
        """What a scan returned, for the rules to check a confirmation against.
        One attempt, bounded by ``timeout``: the caller drops the question on
        any error rather than hold the scan."""
        from datetime import UTC, datetime, timedelta

        self._db.collection("scanReceipts").document(scan_id).set(
            {
                **receipt,
                "createdAt": self._firestore.SERVER_TIMESTAMP,
                "expireAt": datetime.now(UTC) + timedelta(hours=ttl_hours),
            },
            retry=None,
            timeout=timeout,
        )

    def _approved_yes(self) -> Any:  # noqa: ANN401 — SDK Query
        from google.cloud.firestore_v1 import FieldFilter

        return (
            self._db.collection("scanConfirmations")
            .where(filter=FieldFilter("status", "==", "approved"))
            .where(filter=FieldFilter("answer", "==", "yes"))
        )

    def iter_learned_confirmations(self) -> Iterable[ConfirmationRecord]:
        """Every approved "yes" that may be learned, without its crop (a rebuild
        fetches the few it needs)."""
        fields = ["dogId", "createdAt", "reviewedAt", "learned", "pick", "trainingOk"]
        for snap in self._approved_yes().select(fields).stream():
            record = _confirmation_record(snap.id, snap.to_dict() or {}, with_crop=False)
            if record is not None:
                yield record

    def confirmation_crop(self, conf_id: str) -> bytes | None:
        snap = self._db.collection("scanConfirmations").document(conf_id).get(field_paths=["crop"])
        crop = (snap.to_dict() or {}).get("crop") if snap.exists else None
        return bytes(crop) if isinstance(crop, bytes | bytearray) else None

    def receipt_crop_sha(self, conf_id: str) -> str | None:
        """The receipt's crop hash; None once the receipt is gone (24 h TTL)."""
        snap = self._db.collection("scanReceipts").document(conf_id).get(field_paths=["cropSha256"])
        sha = (snap.to_dict() or {}).get("cropSha256") if snap.exists else None
        return sha if isinstance(sha, str) else None

    def write_confirmation_learned(
        self, conf_id: str, learned: dict[str, Any]
    ) -> dict[str, Any] | None:
        """Write ``learned`` unless this model already has one: first writer
        wins, a later one gets the stored value. None when the document is gone,
        no longer an approved yes, or may not be learned (ADR-0039/0040)."""
        from google.cloud import firestore as gcf

        ref = self._db.collection("scanConfirmations").document(conf_id)
        fields = [
            "status",
            "answer",
            "createdAt",
            "reviewedAt",
            "learned",
            "pick",
            "trainingOk",
        ]

        @gcf.transactional
        def run(transaction: Any) -> dict[str, Any] | None:  # noqa: ANN401
            snap = ref.get(field_paths=fields, transaction=transaction)
            data = snap.to_dict() or {} if snap.exists else None
            if data is None or data.get("status") != "approved" or data.get("answer") != "yes":
                return None
            if not may_learn(data):
                return None
            current = data.get("learned")
            if isinstance(current, dict) and current.get("modelId") == learned.get("modelId"):
                return current
            stamp = learned_stamp(data, learned, self._firestore.SERVER_TIMESTAMP)
            transaction.update(ref, {"learned": {**learned, **stamp}})
            return learned

        return run(self._db.transaction())

    def watch_index(
        self,
        embedding_model_id: str,
        *,
        on_photos: Callable[[list[PhotoChange]], None],
        on_dogs: Callable[[list[DogChange]], None],
        stats: SyncStats | None = None,
        on_confirmations: Callable[[list[ConfirmationRecord]], None] | None = None,
        on_pinned_pets: Callable[[set[str]], None] | None = None,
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
        watches = [
            photos_query.on_snapshot(_snapshot_callback("photos", _photo_change, on_photos, stats)),
            self._db.collection("dogs").on_snapshot(
                _snapshot_callback("dogs", _dog_change, on_dogs, stats)
            ),
        ]
        # Approved "yes" confirmations (ADR-0036). Whole documents, crops
        # included: a listen takes no field mask, and a new one needs its crop.
        if on_confirmations is not None:
            watches.append(
                self._approved_yes().on_snapshot(
                    _snapshot_callback(
                        "confirmations", _confirmation_change, on_confirmations, stats
                    )
                )
            )
        # Pets with their pin on (ADR-0038). Every snapshot hands over the whole
        # set, so even an empty first one says "loaded".
        if on_pinned_pets is not None:
            watches.append(self._pet_pins().on_snapshot(_pins_callback(on_pinned_pets, stats)))
        return _FirestoreWatch(*watches)


_META_FIELDS = (
    "status",
    "archivedAt",
    "approxLocation",
    "breedLabel",
    "breedEstimate",
    "kind",
    "registeredBy",
)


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
        kind=_text(data.get("kind")),
        registrant=_text(data.get("registeredBy")),
    )


def _text(value: Any) -> str | None:  # noqa: ANN401 — a field of any type
    return value if isinstance(value, str) and value else None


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

    def __init__(self, *watches: Any) -> None:  # noqa: ANN401 — SDK Watch objects
        self._watches = watches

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


def _confirmation_record(
    conf_id: str, data: dict[str, Any], *, with_crop: bool
) -> ConfirmationRecord | None:
    dog_id = data.get("dogId")
    if not isinstance(dog_id, str) or not dog_id or not may_learn(data):
        return None
    created: Any = data.get("createdAt")
    learned = data.get("learned")
    crop = data.get("crop") if with_crop else None
    return ConfirmationRecord(
        conf_id=conf_id,
        dog_id=dog_id,
        created_at=created.timestamp() if hasattr(created, "timestamp") else 0.0,
        learned=learned if isinstance(learned, dict) else None,
        crop=bytes(crop) if isinstance(crop, bytes | bytearray) else None,
    )


def _confirmation_change(change: Any) -> ConfirmationRecord:  # noqa: ANN401 — SDK DocumentChange
    doc = change.document
    data = doc.to_dict() or {}
    if change.type.name == "REMOVED":
        return ConfirmationRecord(doc.id, str(data.get("dogId", "")), 0.0, removed=True)
    record = _confirmation_record(doc.id, data, with_crop=True)
    return record or ConfirmationRecord(doc.id, "", 0.0, removed=True)


def _pins_callback(
    apply: Callable[[set[str]], None], stats: SyncStats | None
) -> Callable[[Any, Any, Any], None]:
    first = True

    def callback(docs: Any, changes: Any, read_time: Any) -> None:  # noqa: ANN401 — SDK types
        nonlocal first
        try:
            apply({doc.id for doc in docs})
            if stats is not None:
                if first:
                    stats.record_initial_snapshot()
                stats.record_snapshot(len(changes))
            first = False
        except Exception:  # an exception here would end the listener silently
            logger.exception("pin listener callback failed")

    return callback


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
