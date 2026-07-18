"""Firebase Admin layer — token verification, Storage fetch, Firestore writes.

The seam F-008/F-010 plug into. Two design rules:

1. **Lazy SDK.** ``firebase_admin`` (and its native crypto/grpc deps) is
   imported inside functions, never at module top level, so importing this
   module — and running the stub service and its tests — needs no SDK and no
   credentials. Only the real auth/index path pays for it.
2. **Pure validation up front.** :func:`validate_storage_path` is a plain
   function with no SDK dependency: a valid token does not make a request
   honest, so the path shape is checked before any fetch
   (docs/02-architecture/security.md#the-trust-boundary).

Credentials: ambient on Cloud Run (attached service account); locally via
``GOOGLE_APPLICATION_CREDENTIALS`` (docs/04-engineering/environments-and-secrets.md).
"""

from __future__ import annotations

from collections.abc import Iterator
from dataclasses import dataclass
from typing import TYPE_CHECKING, Any

from app.config import get_settings
from app.errors import InvalidImage, NotFound

if TYPE_CHECKING:  # imported only for type checkers, never at runtime
    from app.api.models import Quality

_STORAGE_PREFIX = "dogs/"


def validate_storage_path(dog_id: str, storage_path: str) -> None:
    """Reject any path that is not ``dogs/{dog_id}/photos/<file>``.

    Guards against traversal and cross-dog writes before the service touches
    Storage. Raises ``INVALID_IMAGE`` (a client-bug 4xx) on any mismatch.
    """
    expected_prefix = f"{_STORAGE_PREFIX}{dog_id}/photos/"
    if ".." in storage_path or storage_path.startswith("/"):
        raise InvalidImage("Malformed storage path.")
    if not storage_path.startswith(expected_prefix):
        raise InvalidImage("Storage path does not belong to this dog.")
    if len(storage_path) <= len(expected_prefix):
        raise InvalidImage("Storage path has no photo filename.")


@dataclass(frozen=True)
class IndexedPhoto:
    """One embedded photo, as read for the FAISS rebuild (F-010)."""

    dog_id: str
    photo_id: str
    embedding: list[float]
    embedding_model_id: str


# --- Lazy SDK access ---------------------------------------------------------

_app: Any = None


def _ensure_app() -> None:
    """Initialise the Admin app once (ambient or key-file credentials)."""
    global _app
    if _app is None:
        import firebase_admin  # lazy: see module docstring

        settings = get_settings()
        options: dict[str, str] = {"projectId": settings.firebase_project_id}
        if settings.firebase_storage_bucket:
            options["storageBucket"] = settings.firebase_storage_bucket
        _app = firebase_admin.initialize_app(options=options)


def verify_id_token(token: str) -> str:
    """Verify a Firebase ID token and return its uid (raises on rejection)."""
    _ensure_app()
    from firebase_admin import auth

    decoded = auth.verify_id_token(token)
    return str(decoded["uid"])


def fetch_image(storage_path: str) -> bytes:
    """Download the bytes of a Storage object (raises ``NOT_FOUND`` if absent)."""
    _ensure_app()
    from firebase_admin import storage

    blob = storage.bucket().blob(storage_path)
    if not blob.exists():
        raise NotFound(f"No object at {storage_path}.")
    return bytes(blob.download_as_bytes())


def write_photo_index_fields(
    dog_id: str,
    photo_id: str,
    *,
    embedding: list[float],
    embedding_model_id: str,
    quality: Quality,
) -> None:
    """Write the service-owned fields onto a photo doc (idempotent overwrite)."""
    _ensure_app()
    from firebase_admin import firestore

    doc = (
        firestore.client()
        .collection("dogs")
        .document(dog_id)
        .collection("photos")
        .document(photo_id)
    )
    doc.set(
        {
            "embedding": embedding,
            "embeddingModelId": embedding_model_id,
            "quality": quality.model_dump(by_alias=True),
        },
        merge=True,
    )


def write_breed_estimate(dog_id: str, breed_estimate: dict[str, Any]) -> None:
    """Write ``breedEstimate`` onto a dog doc (first indexed photo only)."""
    _ensure_app()
    from firebase_admin import firestore

    firestore.client().collection("dogs").document(dog_id).set(
        {"breedEstimate": breed_estimate}, merge=True
    )


def iter_indexed_photos(embedding_model_id: str) -> Iterator[IndexedPhoto]:
    """Yield every embedded photo for the active model — the rebuild source.

    A collection-group query over ``photos`` filtered to the active
    ``embeddingModelId``; a model swap rebuilds only over matching vectors
    (docs/03-ai/identification-pipeline.md#stage-3--vector-search)."""
    _ensure_app()
    from firebase_admin import firestore

    query = firestore.client().collection_group("photos").where(
        "embeddingModelId", "==", embedding_model_id
    )
    for snap in query.stream():
        data = snap.to_dict() or {}
        embedding = data.get("embedding")
        if not embedding:
            continue
        yield IndexedPhoto(
            dog_id=snap.reference.parent.parent.id,
            photo_id=snap.id,
            embedding=list(embedding),
            embedding_model_id=embedding_model_id,
        )
