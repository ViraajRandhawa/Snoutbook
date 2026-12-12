"""Erasing a dog on Supabase: the rows in one ``erase_dog`` call, then its
photos in Storage. A dog held by an open report keeps its photos for the
reviewer; the purge job erases it again once the report is handled.

Removing one photo of a dog (sb26): the same rule as on Firebase
(:func:`app.admin.photo_eraser.photo_to_delete`), checked and applied in one
transaction with the dog's row locked, then its Storage object."""

from __future__ import annotations

import logging
from collections import Counter
from typing import Any

from app.admin.dog_purge import DogOutcome
from app.admin.photo_eraser import PhotoRef, photo_to_delete
from app.admin.supa.db import Db
from app.admin.supa.storage import BUCKET, HELD_BUCKET, Storage

log = logging.getLogger(__name__)


def erase_dog(db: Db, dog_id: str, *, dry_run: bool = False) -> DogOutcome:
    r = db.one("select public.erase_dog(%s, %s)", (dog_id, dry_run))
    return DogOutcome(
        dog_id,
        deleted=Counter({k: int(v) for k, v in (r.get("deleted") or {}).items()}),
        held_comments=sorted(r.get("held_comments") or []),
        held_by_dog_report=bool(r.get("held_by_dog_report")),
    )


class SupabaseDogEraser:
    def __init__(self, db: Db, storage: Storage) -> None:
        self._db, self._storage = db, storage

    def erase(self, dog_id: str) -> DogOutcome:
        outcome = erase_dog(self._db, dog_id)
        if not outcome.held_by_dog_report:
            try:
                self._storage.remove_dog(dog_id)
            except Exception as exc:  # noqa: BLE001 — logged, never fatal
                log.warning("dog %s: Storage cleanup skipped (%s)", dog_id, type(exc).__name__)
        log.info(outcome.line(dry_run=False))
        return outcome


class SupabasePhotoEraser:
    """``PhotoEraser`` on Postgres and Storage. The search vector is the row's
    ``embedding``, so it goes with the row; the route drops it from this
    container's index and the change log does the same on the others."""

    def __init__(self, db: Db, storage: Storage) -> None:
        self._db, self._storage = db, storage

    def erase(self, dog_id: str, photo_id: str, minimum: int) -> None:
        def work(cur: Any) -> PhotoRef:  # noqa: ANN401 — psycopg cursor
            # The lock: two removals at once can't take the dog below the minimum.
            cur.execute("select primary_photo_id from dogs where id = %s for update", (dog_id,))
            dog = cur.fetchone()
            cur.execute(
                "select id, type, created_at, storage_path from dog_photos where dog_id = %s",
                (dog_id,),
            )
            photos = [
                PhotoRef(photo_id=r[0], type=r[1], created_at=r[2], storage_path=r[3])
                for r in cur.fetchall()
            ]
            target = photo_to_delete(photos, dog[0] if dog else None, photo_id, minimum)
            cur.execute("delete from dog_photos where id = %s and dog_id = %s", (photo_id, dog_id))
            return target

        target = self._db.run(work)
        # Only objects in this dog's own folder (BUG-009).
        names = {f"{dog_id}/{photo_id}.jpg"}
        if target.storage_path and target.storage_path.startswith(f"{dog_id}/"):
            names.add(target.storage_path)
        try:
            for bucket in (BUCKET, HELD_BUCKET):  # a held photo's bytes are private
                self._storage.remove(sorted(names), bucket=bucket)
        except Exception as exc:  # noqa: BLE001 — logged, never fatal: the row is gone
            log.warning("dog %s: Storage cleanup skipped (%s)", dog_id, type(exc).__name__)
        log.info("dog %s: photo %s removed by its owner", dog_id, photo_id)
