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

from collections.abc import Iterable
from typing import TYPE_CHECKING, Any

from app.api.schemas import Quality
from app.config import Settings
from app.errors import NotFound
from app.pipeline.ranking import BreedGuess, DogMeta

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
        blob = self._bucket.blob(storage_path)
        if not blob.exists():
            raise NotFound(f"No image at {storage_path}")
        return blob.download_as_bytes()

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

    def iter_indexable_photos(self) -> Iterable[tuple[str, str, str]]:
        """Every body/face photo as (dogId, photoId, storagePath) — the backfill
        source (re-embed for a model swap). Not part of the AdminStore protocol;
        only scripts/backfill_embeddings.py needs it."""
        from google.cloud.firestore_v1 import FieldFilter

        query = self._db.collection_group("photos").where(
            filter=FieldFilter("type", "in", ["body", "face"])
        )
        for doc in query.stream():
            data = doc.to_dict() or {}
            storage_path = data.get("storagePath")
            if not storage_path:
                continue
            dog_id = doc.reference.parent.parent.id
            yield dog_id, doc.id, storage_path

    def get_dog_meta(self, dog_ids: list[str]) -> dict[str, DogMeta]:
        result: dict[str, DogMeta] = {}
        for dog_id in dog_ids:
            snap = self._db.collection("dogs").document(dog_id).get()
            if not snap.exists:
                continue
            data = snap.to_dict() or {}
            geohash = (data.get("approxLocation") or {}).get("geohash")
            result[dog_id] = DogMeta(breed_top=_breed_signal(data), geohash=geohash)
        return result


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
