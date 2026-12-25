"""The pack board's door for the web app (ADR-0031): the protocol the routes
use, the Firestore implementation over ``scoreboard.py``, and an in-memory one
for stub mode and the tests."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any, Protocol

from app.admin.scoreboard import (
    DogScan,
    Meet,
    Offer,
    Undo,
    area_picked,
    close_offer,
    find_offer,
    offer,
    picked,
    record_add,
    record_dog_scan,
    record_meet,
    refresh_name,
    undo_pick,
)

# find_offer's scan id for "the camera offer only": a camera ("Could this be?")
# offer is kept without a scan id, under scan_key '' in pending_meets.
CAMERA_OFFER = ""


class Board(Protocol):
    def record_meet(
        self, uid: str, dog_id: str, owner_uid: str | None, scan_id: str | None = None
    ) -> Meet | None: ...

    def offer(self, uid: str, dog_ids: list[str], scan_id: str | None = None) -> None: ...

    def find_offer(self, uid: str, dog_id: str, scan_id: str | None = None) -> Offer | None: ...

    def picked(self, uid: str, dog_id: str, scan_id: str, below: float) -> bool: ...

    def area_picked(self, uid: str, dog_id: str, scan_id: str) -> bool: ...

    def record_dog_scan(
        self, uid: str, dog_id: str, scan_id: str | None = None
    ) -> DogScan | None: ...

    def undo_pick(self, uid: str, scan_id: str) -> Undo | None: ...

    def close_offer(self, uid: str, scan_id: str | None = None) -> None: ...

    def record_add(self, uid: str, dog_id: str) -> int | None: ...

    def refresh_name(self, uid: str) -> None: ...

    def take_scan(self, uid: str, limit: int) -> bool: ...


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

    def find_offer(self, uid: str, dog_id: str, scan_id: str | None = None) -> Offer | None:
        found = find_offer(self._db, uid, dog_id)
        if found is not None and scan_id is not None and (found.scan_id or "") != scan_id:
            return None  # one offer per uid on Firestore: a named scan must be it
        return found

    def picked(self, uid: str, dog_id: str, scan_id: str, below: float) -> bool:
        return picked(self._db, uid, dog_id, scan_id, below)

    def area_picked(self, uid: str, dog_id: str, scan_id: str) -> bool:
        return area_picked(self._db, uid, dog_id, scan_id)

    def record_dog_scan(self, uid: str, dog_id: str, scan_id: str | None = None) -> DogScan | None:
        return record_dog_scan(self._db, uid, dog_id, scan_id=scan_id)

    def undo_pick(self, uid: str, scan_id: str) -> Undo | None:
        return undo_pick(self._db, uid, scan_id)

    def close_offer(self, uid: str, scan_id: str | None = None) -> None:
        close_offer(self._db, uid)

    def record_add(self, uid: str, dog_id: str) -> int | None:
        return record_add(self._db, uid, dog_id)

    def refresh_name(self, uid: str) -> None:
        refresh_name(self._db, uid)

    def take_scan(self, uid: str, limit: int) -> bool:
        return True  # not counted on Firestore


@dataclass
class RecordingBoard:
    """In memory: what was recorded, in order. Same once-only rules."""

    meets: list[tuple[str, str, str | None]] = field(default_factory=list)
    # uid -> its open offers, oldest first, as pending_meets keeps them (M12): one
    # row per scan (None = the camera scan's), the 3 newest.
    offer_rows: dict[str, list[tuple[str | None, list[str]]]] = field(default_factory=dict)
    adds: list[tuple[str, str]] = field(default_factory=list)
    renamed: list[str] = field(default_factory=list)
    # scanId -> (uid, dogId, score) picked.
    picks: dict[str, tuple[str, str, float | None]] = field(default_factory=dict)
    # Area picks (ADR-0044): scanId -> (uid, dogId); dog board counts as (uid, dogId).
    area_picks: dict[str, tuple[str, str]] = field(default_factory=dict)
    dog_scans: list[tuple[str, str]] = field(default_factory=list)
    # dogId -> its registrant, for the "not your own dog" check of the dog board.
    dog_owners: dict[str, str] = field(default_factory=dict)
    # (uid, dogId) -> the points its meet earned, and the scans "Not {name}?" took back.
    meet_points: dict[tuple[str, str], int] = field(default_factory=dict)
    undone: list[str] = field(default_factory=list)

    def take_scan(self, uid: str, limit: int) -> bool:
        return True

    def record_meet(
        self, uid: str, dog_id: str, owner_uid: str | None, scan_id: str | None = None
    ) -> Meet | None:
        if uid == owner_uid or any(m[:2] == (uid, dog_id) for m in self.meets):
            return None
        first = not any(m[1] == dog_id for m in self.meets)
        self.meets.append((uid, dog_id, owner_uid))
        self.meet_points[(uid, dog_id)] = 15 if first else 5
        return Meet(dog_id=dog_id, points=15 if first else 5, first=first)

    @property
    def offers(self) -> dict[str, list[str]]:
        """uid -> the dogs of its newest offer."""
        return {uid: rows[-1][1] for uid, rows in self.offer_rows.items()}

    @property
    def offer_scans(self) -> dict[str, str]:
        """uid -> the pick scan its newest offer belongs to, if any."""
        return {u: r[-1][0] for u, r in self.offer_rows.items() if r[-1][0] is not None}

    def offer(self, uid: str, dog_ids: list[str], scan_id: str | None = None) -> None:
        rows = [r for r in self.offer_rows.get(uid, []) if r[0] != scan_id]
        self.offer_rows[uid] = [*rows, (scan_id, list(dog_ids))][-3:]

    def find_offer(self, uid: str, dog_id: str, scan_id: str | None = None) -> Offer | None:
        for sid, dogs in reversed(self.offer_rows.get(uid, [])):
            if (sid is not None or dog_id in dogs) and (scan_id is None or (sid or "") == scan_id):
                return Offer(scan_id=sid)
        return None

    def picked(self, uid: str, dog_id: str, scan_id: str, below: float) -> bool:
        pick = self.picks.get(scan_id)
        return (
            pick is not None
            and pick[:2] == (uid, dog_id)
            and pick[2] is not None
            and pick[2] < below
        )

    def area_picked(self, uid: str, dog_id: str, scan_id: str) -> bool:
        return self.area_picks.get(scan_id) == (uid, dog_id)

    def record_dog_scan(self, uid: str, dog_id: str, scan_id: str | None = None) -> DogScan | None:
        """Once per person per dog (the tests' "day" never ends)."""
        if self.dog_owners.get(dog_id) == uid or (uid, dog_id) in self.dog_scans:
            return None
        others = len({u for u, d in self.dog_scans if d == dog_id})
        self.dog_scans.append((uid, dog_id))
        return DogScan(week_pickers=others, first_this_week=others == 0)

    def close_offer(self, uid: str, scan_id: str | None = None) -> None:
        rows = [r for r in self.offer_rows.get(uid, []) if scan_id is not None and r[0] != scan_id]
        if rows:
            self.offer_rows[uid] = rows
        else:
            self.offer_rows.pop(uid, None)

    def undo_pick(self, uid: str, scan_id: str) -> Undo | None:
        """Takes back [uid]'s stored pick of [scan_id] and what it counted."""
        stored = self.area_picks.get(scan_id) or self.picks.get(scan_id, (None, None))[:2]
        if stored[0] != uid or stored[1] is None:
            return None
        dog_id = stored[1]
        self.area_picks.pop(scan_id, None)
        self.picks.pop(scan_id, None)
        points = self.meet_points.pop((uid, dog_id), 0)
        self.meets = [m for m in self.meets if m[:2] != (uid, dog_id)]
        self.dog_scans = [d for d in self.dog_scans if d != (uid, dog_id)]
        self.offer(uid, [], scan_id)  # its own scan's offer opens again
        self.undone.append(scan_id)
        return Undo(dog_id=dog_id, points=points)

    def record_add(self, uid: str, dog_id: str) -> int | None:
        if any(a[1] == dog_id for a in self.adds):
            return None
        self.adds.append((uid, dog_id))
        return 10

    def refresh_name(self, uid: str) -> None:
        self.renamed.append(uid)
