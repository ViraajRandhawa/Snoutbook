"""The pack board's door for the web app (ADR-0031): the protocol the routes
use, the Firestore implementation over ``scoreboard.py``, and an in-memory one
for stub mode and the tests."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any, Protocol

from app.admin.scoreboard import (
    Meet,
    offer,
    record_add,
    record_meet,
    set_show_name,
    was_offered,
)


class Board(Protocol):
    def record_meet(self, uid: str, dog_id: str, owner_uid: str | None) -> Meet | None: ...

    def offer(self, uid: str, dog_ids: list[str]) -> None: ...

    def was_offered(self, uid: str, dog_id: str) -> bool: ...

    def record_add(self, uid: str, dog_id: str) -> int | None: ...

    def set_show_name(self, uid: str, show: bool) -> None: ...


class FirestoreBoard:
    """Admin SDK writes; firestore.rules lets no client write any of it."""

    def __init__(self, db: Any = None) -> None:  # noqa: ANN401 — the SDK client
        if db is None:
            from firebase_admin import firestore

            db = firestore.client()
        self._db = db

    def record_meet(self, uid: str, dog_id: str, owner_uid: str | None) -> Meet | None:
        return record_meet(self._db, uid, dog_id, owner_uid)

    def offer(self, uid: str, dog_ids: list[str]) -> None:
        offer(self._db, uid, dog_ids)

    def was_offered(self, uid: str, dog_id: str) -> bool:
        return was_offered(self._db, uid, dog_id)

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

    def record_meet(self, uid: str, dog_id: str, owner_uid: str | None) -> Meet | None:
        if uid == owner_uid or any(m[:2] == (uid, dog_id) for m in self.meets):
            return None
        first = not any(m[1] == dog_id for m in self.meets)
        self.meets.append((uid, dog_id, owner_uid))
        return Meet(dog_id=dog_id, points=15 if first else 5, first=first)

    def offer(self, uid: str, dog_ids: list[str]) -> None:
        self.offers[uid] = list(dog_ids)

    def was_offered(self, uid: str, dog_id: str) -> bool:
        return dog_id in self.offers.get(uid, [])

    def record_add(self, uid: str, dog_id: str) -> int | None:
        if any(a[1] == dog_id for a in self.adds):
            return None
        self.adds.append((uid, dog_id))
        return 10

    def set_show_name(self, uid: str, show: bool) -> None:
        self.show_name[uid] = show
