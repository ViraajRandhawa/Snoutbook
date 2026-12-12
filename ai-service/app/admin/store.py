"""AdminStore protocol + in-memory implementation.

The protocol is exactly what the pipeline needs from persistence: fetch an image,
write embedding/quality/breed back, and stream every active-model vector for the
boot rebuild. The in-memory store makes the whole pipeline runnable without
Firebase (local smoke + tests); the Firebase store (firebase.py) is the prod door.
"""

from __future__ import annotations

from collections.abc import Iterable
from dataclasses import dataclass, field
from typing import Any, Protocol

from app.api.schemas import Quality
from app.errors import NotFound
from app.pipeline.confirmations import ConfirmationRecord, learned_stamp, may_learn
from app.pipeline.ranking import BreedGuess, DogMeta


class AdminStore(Protocol):
    """Persistence surface for the pipeline. All writes use server-side identity."""

    def fetch_image(self, storage_path: str) -> bytes: ...

    def write_photo_embedding(
        self,
        dog_id: str,
        photo_id: str,
        *,
        embedding: list[float],
        embedding_model_id: str,
        quality: Quality,
    ) -> None: ...

    def get_dog_registrant(self, dog_id: str) -> str | None: ...

    def has_other_indexed_photo(self, dog_id: str, photo_id: str) -> bool: ...

    def write_dog_breed_estimate(self, dog_id: str, breed_estimate: dict[str, Any]) -> None: ...

    def iter_active_embeddings(
        self, embedding_model_id: str
    ) -> Iterable[tuple[str, str, list[float]]]: ...

    def get_dog_meta(self, dog_ids: list[str]) -> dict[str, DogMeta]: ...

    def iter_dog_meta(self) -> Iterable[tuple[str, DogMeta]]:
        """Every existing dog's ranking meta (status, area, breed), one read per
        dog, streamed with each index rebuild (ADR-0029). A dog absent here does
        not exist: its photos are left out of the index."""
        ...

    def confirmation_crop(self, conf_id: str) -> bytes | None: ...

    def receipt_crop_sha(self, conf_id: str) -> str | None: ...

    def write_confirmation_learned(
        self, conf_id: str, learned: dict[str, Any]
    ) -> dict[str, Any] | None: ...


@dataclass
class _PhotoRecord:
    dog_id: str
    embedding: list[float]
    embedding_model_id: str
    quality: Quality


@dataclass
class InMemoryAdminStore:
    """Non-persistent AdminStore for local runs and tests.

    Seed ``images`` with {storagePath: jpeg-bytes} before use. Everything the
    pipeline writes lands in these dicts, so a test can assert on them.
    """

    images: dict[str, bytes] = field(default_factory=dict)
    photos: dict[str, _PhotoRecord] = field(default_factory=dict)  # keyed by photo_id
    dog_breed: dict[str, dict[str, Any]] = field(default_factory=dict)
    dog_meta: dict[str, DogMeta] = field(default_factory=dict)
    # dogId -> registeredBy uid. Empty means "no dogs exist", which is what an
    # authorization check should see in a fresh in-memory store.
    dog_registrant: dict[str, str] = field(default_factory=dict)
    # Scan confirmations (ADR-0036): scanId -> receipt, confId -> document
    # ({dogId, answer, status, crop, createdAt: float seconds, learned?}).
    receipts: dict[str, dict[str, Any]] = field(default_factory=dict)
    confirmations: dict[str, dict[str, Any]] = field(default_factory=dict)

    # Pets whose pin is on (ADR-0038).
    pinned_pets: set[str] = field(default_factory=set)

    def iter_pinned_pets(self) -> Iterable[str]:
        return list(self.pinned_pets)

    def write_scan_receipt(
        self, scan_id: str, receipt: dict[str, Any], *, timeout: float, ttl_hours: int
    ) -> None:
        self.receipts[scan_id] = dict(receipt)

    def _approved_yes(self) -> Iterable[tuple[str, dict[str, Any]]]:
        for conf_id, doc in self.confirmations.items():
            if doc.get("status") == "approved" and doc.get("answer") == "yes":
                yield conf_id, doc

    def iter_learned_confirmations(self) -> Iterable[ConfirmationRecord]:
        for conf_id, doc in self._approved_yes():
            if not may_learn(doc):
                continue
            yield ConfirmationRecord(
                conf_id, doc["dogId"], float(doc.get("createdAt", 0.0)), doc.get("learned")
            )

    def confirmation_crop(self, conf_id: str) -> bytes | None:
        return self.confirmations.get(conf_id, {}).get("crop")

    def receipt_crop_sha(self, conf_id: str) -> str | None:
        return self.receipts.get(conf_id, {}).get("cropSha256")

    def write_confirmation_learned(
        self, conf_id: str, learned: dict[str, Any]
    ) -> dict[str, Any] | None:
        doc = self.confirmations.get(conf_id)
        if doc is None or doc.get("status") != "approved" or doc.get("answer") != "yes":
            return None
        if not may_learn(doc):
            return None
        current = doc.get("learned")
        if isinstance(current, dict) and current.get("modelId") == learned.get("modelId"):
            return current
        # No server clock here, so no new stamp; a plain answer keeps its old one.
        kept = {} if doc.get("trainingOk") is True else learned_stamp(doc, learned, None)
        doc["learned"] = {**learned, **kept}
        return doc["learned"]

    def get_dog_registrant(self, dog_id: str) -> str | None:
        return self.dog_registrant.get(dog_id)

    def fetch_image(self, storage_path: str) -> bytes:
        try:
            return self.images[storage_path]
        except KeyError as exc:
            raise NotFound(f"No image at {storage_path}") from exc

    def write_photo_embedding(
        self,
        dog_id: str,
        photo_id: str,
        *,
        embedding: list[float],
        embedding_model_id: str,
        quality: Quality,
    ) -> None:
        self.photos[photo_id] = _PhotoRecord(dog_id, embedding, embedding_model_id, quality)

    def has_other_indexed_photo(self, dog_id: str, photo_id: str) -> bool:
        return any(rec.dog_id == dog_id and pid != photo_id for pid, rec in self.photos.items())

    def write_dog_breed_estimate(self, dog_id: str, breed_estimate: dict[str, Any]) -> None:
        self.dog_breed[dog_id] = breed_estimate
        # Keep soft-signal meta coherent with what we just stored.
        top = [BreedGuess(g["label"], g["confidence"]) for g in breed_estimate["top"]]
        meta = self.dog_meta.get(dog_id, DogMeta())
        meta.breed_top = top
        self.dog_meta[dog_id] = meta

    def iter_active_embeddings(
        self, embedding_model_id: str
    ) -> Iterable[tuple[str, str, list[float]]]:
        for photo_id, rec in self.photos.items():
            if rec.embedding_model_id == embedding_model_id:
                yield photo_id, rec.dog_id, rec.embedding

    def get_dog_meta(self, dog_ids: list[str]) -> dict[str, DogMeta]:
        known = set(self.dog_registrant) | {rec.dog_id for rec in self.photos.values()}
        return {
            d: self.dog_meta.get(d, DogMeta()) for d in dog_ids if d in self.dog_meta or d in known
        }

    def iter_dog_meta(self) -> Iterable[tuple[str, DogMeta]]:
        # Any dog the store knows of exists here: tests seed photos without a
        # dog document, and those dogs must stay searchable.
        known = set(self.dog_meta) | set(self.dog_registrant)
        known |= {rec.dog_id for rec in self.photos.values()}
        for dog_id in sorted(known):
            yield dog_id, self.dog_meta.get(dog_id, DogMeta())
