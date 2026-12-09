"""Erasing a dog on Supabase: the rows in one ``erase_dog`` call, then its
photos in Storage. A dog held by an open report keeps its photos for the
reviewer; the purge job erases it again once the report is handled."""

from __future__ import annotations

import logging
from collections import Counter

from app.admin.dog_purge import DogOutcome
from app.admin.supa.db import Db
from app.admin.supa.storage import Storage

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
                self._storage.remove(self._storage.list_names(dog_id))
            except Exception as exc:  # noqa: BLE001 — logged, never fatal
                log.warning("dog %s: Storage cleanup skipped (%s)", dog_id, type(exc).__name__)
        log.info(outcome.line(dry_run=False))
        return outcome
