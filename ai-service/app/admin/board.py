"""The pack board's door for the web app (ADR-0031): the protocol the routes
use, the Firestore implementation over ``scoreboard.py``, and an in-memory one
for stub mode and the tests."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any, Protocol

from app.admin.scoreboard import (
    Meet,
    Offer,
    close_offer,
    find_offer,
    offer,
    picked,
    record_add,
    record_meet,
    set_show_name,
)


class Board(Protocol):
    def record_meet(
        self, uid: str, dog_id: str, owner_uid: str | None, scan_id: str | None = None
    ) -> Meet | None: ...

    def offer(self, uid: str, dog_ids: list[str], scan_id: str | None = None) -> None: ...

    def find_offer(self, uid: str, dog_id: str) -> Offer | None: ...

    def picked(self, uid: str, dog_id: str, scan_id: str, below: float) -> bool: ...

    def close_offer(self, uid: str) -> None: ...

    def record_add(self, uid: str, dog_id: str) -> int | None: ...

    def set_show_name(self, uid: str, show: bool) -> None: ...


class FirestoreBoard:
    """Admin SDK writes; firestore.rules lets no client write any of it."""

    def __init__(self, db: Any = None) -> None:  # noqa: ANN401 — the SDK client
        if db is None:
            from firebase_admin import firestore

            db = firestore.client()
        self._db = db

    def record_meet(
        self, uid: str, dog_id: str, owner_uid: str | None, scan_id: str | None = None
    ) -> Meet | None:
        return record_meet(self._db, uid, dog_id, owner_uid, scan_id=scan_id)

    def offer(self, uid: str, dog_ids: list[str], scan_id: str | None = None) -> None:
        offer(self._db, uid, dog_ids, scan_id)

    def find_offer(self, uid: str, dog_id: str) -> Offer | None:
        return find_offer(self._db, uid, dog_id)

    def picked(self, uid: str, dog_id: str, scan_id: str, below: float) -> bool:
        return picked(self._db, uid, dog_id, scan_id, below)

    def close_offer(self, uid: str) -> None:
        close_offer(self._db, uid)

    def record_add(self, uid: str, dog_id: str) -> int | None:
        return record_add(self._db, uid, dog_id)

    def set_show_name(self, uid: str, show: bool) -> None:
        set_show_name(self._db, uid, show)


@dataclass
class RecordingBoard:
    """In memory: what was recorded, in order. Same once-only rules."""

    meets: list[tuple[str, str, str | None]] = field(default_factory=list)
    offers: dict[str, list[str]] = field(default_factory=dict)
    adds: list[tuple[str, str]] = field(default_factory=list)
    show_name: dict[str, bool] = field(default_factory=dict)
    # uid -> the pick scan its offer belongs to; scanId -> (uid, dogId, score) picked.
    offer_scans: dict[str, str] = field(default_factory=dict)
    picks: dict[str, tuple[str, str, float | None]] = field(default_factory=dict)

    def record_meet(
        self, uid: str, dog_id: str, owner_uid: str | None, scan_id: str | None = None
    ) -> Meet | None:
        if uid == owner_uid or any(m[:2] == (uid, dog_id) for m in self.meets):
            return None
        first = not any(m[1] == dog_id for m in self.meets)
        self.meets.append((uid, dog_id, owner_uid))
        return Meet(dog_id=dog_id, points=15 if first else 5, first=first)

    def offer(self, uid: str, dog_ids: list[str], scan_id: str | None = None) -> None:
        self.offers[uid] = list(dog_ids)
        self.offer_scans.pop(uid, None)
        if scan_id is not None:
            self.offer_scans[uid] = scan_id

    def find_offer(self, uid: str, dog_id: str) -> Offer | None:
        scan_id = self.offer_scans.get(uid)
        if scan_id is None and dog_id not in self.offers.get(uid, []):
            return None
        return Offer(scan_id=scan_id)

    def picked(self, uid: str, dog_id: str, scan_id: str, below: float) -> bool:
        pick = self.picks.get(scan_id)
        return (
            pick is not None
            and pick[:2] == (uid, dog_id)
            and pick[2] is not None
            and pick[2] < below
        )

    def close_offer(self, uid: str) -> None:
        self.offers.pop(uid, None)
        self.offer_scans.pop(uid, None)

    def record_add(self, uid: str, dog_id: str) -> int | None:
        if any(a[1] == dog_id for a in self.adds):
            return None
        self.adds.append((uid, dog_id))
        return 10

    def set_show_name(self, uid: str, show: bool) -> None:
        self.show_name[uid] = show
