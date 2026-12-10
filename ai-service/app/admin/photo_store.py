"""Where the service stores a checked dog photo (ADR-0052), behind one interface.

``SupabasePhotoStore`` (``app/admin/supa/photos.py``) is the real one: the
``photo_checks`` row, the object in ``dog-photos`` or ``dog-photos-held``.
``InMemoryPhotoStore`` is the test double. The Firebase backend has none: its
photos are uploaded by the app (frozen, ADR-0049)."""

from __future__ import annotations

import secrets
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

    def avatar_check(self, uid: str) -> str | None:
        """None when ``uid`` may store a profile photo now, else why not:
        no-profile, daily-cap, storage-cap."""
        ...

    def put_avatar(
        self, uid: str, data: bytes | None, *, verdict: Verdict, score: float, model_id: str
    ) -> str | None:
        """Record the check; for a clean photo store it as ``uid``'s profile photo,
        drop the one before, and return the new path (None when refused)."""
        ...

    def remove_avatar(self, uid: str) -> None:
        """Take ``uid``'s profile photo off the profile and out of storage."""
        ...


@dataclass
class InMemoryPhotoStore:
    refuse: str | None = None
    objects: dict[tuple[str, str], bytes] = field(default_factory=dict)  # (bucket, name)
    checks: dict[str, tuple[str, str, Verdict, float]] = field(default_factory=dict)
    images: dict[str, float] = field(default_factory=dict)
    avatars: dict[str, str] = field(default_factory=dict)  # uid -> path
    avatar_checks: list[tuple[str, Verdict]] = field(default_factory=list)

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

    def avatar_check(self, uid: str) -> str | None:
        return self.refuse

    def put_avatar(
        self, uid: str, data: bytes | None, *, verdict: Verdict, score: float, model_id: str
    ) -> str | None:
        self.avatar_checks.append((uid, verdict))
        if data is None or verdict != "ok":
            return None
        path = f"{uid}/{secrets.token_hex(16)}.jpg"
        self.objects[("avatars", path)] = data
        self._drop_avatars(uid, keep=path)
        self.avatars[uid] = path
        return path

    def remove_avatar(self, uid: str) -> None:
        self.avatars.pop(uid, None)
        self._drop_avatars(uid, keep=None)

    def _drop_avatars(self, uid: str, *, keep: str | None) -> None:
        for key in [k for k in self.objects if k[0] == "avatars" and k[1].startswith(f"{uid}/")]:
            if key[1] != keep:
                del self.objects[key]
