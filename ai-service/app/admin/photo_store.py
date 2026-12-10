"""Where the service stores a checked dog photo (ADR-0052), behind one interface.

``SupabasePhotoStore`` (``app/admin/supa/photos.py``) is the real one: the
``photo_checks`` row, the object in ``dog-photos`` or ``dog-photos-held``.
``InMemoryPhotoStore`` is the test double. The Firebase backend has none: its
photos are uploaded by the app (frozen, ADR-0049)."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Protocol

from app.pipeline.nsfw import Verdict


class PhotoStore(Protocol):
    def upload_check(self, uid: str, dog_id: str, photo_id: str) -> str | None:
        """None when ``uid`` may store this photo now, else why not: bad-name,
        not-your-dog, exists, daily-cap, storage-cap."""
        ...

    def put(
        self,
        uid: str,
        dog_id: str,
        photo_id: str,
        data: bytes | None,
        *,
        verdict: Verdict,
        score: float,
        model_id: str,
    ) -> None:
        """Record the check; store ``data`` unless refused."""
        ...

    def vouch_images(self, uid: str, checked: list[tuple[str, float]]) -> None:
        """Record (sha256 of the base64 text, score) for heroes and thumbnails."""
        ...


@dataclass
class InMemoryPhotoStore:
    refuse: str | None = None
    objects: dict[tuple[str, str], bytes] = field(default_factory=dict)  # (bucket, name)
    checks: dict[str, tuple[str, str, Verdict, float]] = field(default_factory=dict)
    images: dict[str, float] = field(default_factory=dict)

    def upload_check(self, uid: str, dog_id: str, photo_id: str) -> str | None:
        prev = self.checks.get(photo_id)
        if prev is not None and prev[:2] != (uid, dog_id):
            return "exists"
        return self.refuse

    def put(
        self,
        uid: str,
        dog_id: str,
        photo_id: str,
        data: bytes | None,
        *,
        verdict: Verdict,
        score: float,
        model_id: str,
    ) -> None:
        name = f"{dog_id}/{photo_id}.jpg"
        for bucket in ("dog-photos", "dog-photos-held"):
            self.objects.pop((bucket, name), None)
        if data is not None and verdict != "rejected":
            bucket = "dog-photos-held" if verdict == "held" else "dog-photos"
            self.objects[(bucket, name)] = data
        self.checks[photo_id] = (uid, dog_id, verdict, score)

    def vouch_images(self, uid: str, checked: list[tuple[str, float]]) -> None:
        self.images.update(dict(checked))
