"""``PhotoStore`` on Postgres and Storage (ADR-0052, migration ..._photo_safety.sql).

The service is the only writer of dog photos: a clean one goes to the public
``dog-photos`` bucket, a borderline one to the private ``dog-photos-held``, a
refused one nowhere. Each leaves a ``photo_checks`` row, which the daily cap
counts and ``_attach_photo`` requires. A retry with other bytes may change the
verdict: the object then leaves the bucket it was in."""

from __future__ import annotations

import secrets

from app.admin.supa.db import Db
from app.admin.supa.storage import AVATAR_BUCKET, BUCKET, HELD_BUCKET, Storage
from app.pipeline.nsfw import Verdict


class SupabasePhotoStore:
    def __init__(self, db: Db, storage: Storage) -> None:
        self._db, self._storage = db, storage

    def upload_check(self, uid: str, dog_id: str, photo_id: str) -> str | None:
        reason = self._db.one(
            "select public.photo_upload_check(%s::uuid, %s, %s)", (uid, dog_id, photo_id)
        )
        return reason if isinstance(reason, str) else None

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
        prev = self._db.one("select verdict from photo_checks where photo_id = %s", (photo_id,))
        if data is not None and verdict != "rejected":
            self._storage.upload(name, data, bucket=HELD_BUCKET if verdict == "held" else BUCKET)
        stale = {"ok": BUCKET, "held": HELD_BUCKET}.get(prev or "")
        if stale and prev != verdict:
            self._storage.remove([name], bucket=stale)
        self._db.one(
            "insert into photo_checks (photo_id, dog_id, uid, verdict, score, model_id)"
            " values (%s, %s, %s::uuid, %s, %s, %s) on conflict (photo_id) do update"
            " set verdict = excluded.verdict, score = excluded.score, model_id = excluded.model_id"
            " where photo_checks.uid = excluded.uid and photo_checks.dog_id = excluded.dog_id"
            " returning 1",
            (photo_id, dog_id, uid, verdict, score, model_id),
        )

    def vouch_images(self, uid: str, checked: list[tuple[str, float]]) -> None:
        for sha, score in checked:
            self._db.one(
                "insert into image_checks (sha256, uid, score) values (%s, %s::uuid, %s)"
                " on conflict (sha256) do update set created_at = now() returning 1",
                (sha, uid, score),
            )

    # Profile photos (migration ..._avatars.sql): only a clean one is stored, under a
    # new random name each time so a cached old one never stands in for the new.
    def avatar_check(self, uid: str) -> str | None:
        reason = self._db.one("select public.avatar_upload_check(%s::uuid)", (uid,))
        return reason if isinstance(reason, str) else None

    def put_avatar(
        self, uid: str, data: bytes | None, *, verdict: Verdict, score: float, model_id: str
    ) -> str | None:
        self._db.one(
            "insert into avatar_checks (uid, verdict, score, model_id)"
            " values (%s::uuid, %s, %s, %s) returning 1",
            (uid, verdict, score, model_id),
        )
        if data is None or verdict != "ok":
            return None
        path = f"{uid}/{secrets.token_hex(16)}.jpg"
        self._storage.upload(path, data, bucket=AVATAR_BUCKET)
        self._db.one(
            "update profiles set avatar_path = %s where id = %s::uuid returning 1", (path, uid)
        )
        self._drop(uid, keep=path)
        return path

    def remove_avatar(self, uid: str) -> None:
        self._db.one(
            "update profiles set avatar_path = null where id = %s::uuid returning 1", (uid,)
        )
        self._drop(uid, keep=None)

    def _drop(self, uid: str, *, keep: str | None) -> None:
        stale = [n for n in self._storage.list_names(uid, bucket=AVATAR_BUCKET) if n != keep]
        self._storage.remove(stale, bucket=AVATAR_BUCKET)
