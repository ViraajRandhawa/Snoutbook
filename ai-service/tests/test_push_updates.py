"""Unit tests for M3 PR 1 (types 1–5 push wording, per-user caps, queue drain)."""

from __future__ import annotations

from typing import Any

from app.admin.push import (
    DOG_NOTE,
    DOG_SCANNED,
    NEAR_NEW,
    NEAR_SEEN,
    NOTE_REPLY,
    Push,
)
from app.admin.supa.push import SupabaseNotifier, drain_queue


class _FakeSender:
    def __init__(self, dead: set[str] | None = None) -> None:
        self.sent: list[tuple[list[str], Push]] = []
        self._dead = dead or set()

    def to_tokens(self, tokens: list[str], push: Push) -> list[str]:
        self.sent.append((list(tokens), push))
        return [t for t in tokens if t in self._dead]


class _FakeDb:
    def __init__(
        self,
        *,
        dog: tuple[Any, ...] | None = None,
        cell_rows: list[tuple[Any, ...]] | None = None,
        owner_tokens: list[str] | None = None,
        queue_rows: list[tuple[Any, ...]] | None = None,
        comment_tokens: dict[str, list[str]] | None = None,
    ) -> None:
        self.dog = dog
        self.cell_rows = cell_rows or []
        self.owner_tokens = owner_tokens or []
        self.queue_rows = queue_rows or []
        self.comment_tokens = comment_tokens or {}
        self.counts: dict[str, int] = {}
        self.sent_ids: list[int] = []
        self.failed_ids: list[int] = []
        self.deleted_tokens: list[str] = []

    def all(self, sql: str, params: tuple[Any, ...] = ()) -> list[tuple[Any, ...]]:
        if "from dogs d" in sql:
            return [self.dog] if self.dog else []
        if "from push_cells c" in sql:
            return self.cell_rows
        if "and dog_scanned" in sql:
            return [(t,) for t in self.owner_tokens]
        if "from push_queue" in sql:
            return self.queue_rows
        if "and comments and platform = 'ios'" in sql:
            return [(t,) for t in self.comment_tokens.get(str(params[0]), [])]
        return []

    def one(self, sql: str, params: tuple[Any, ...] = ()) -> Any:
        if "public.push_take" in sql:
            key, limit = str(params[0]), int(params[1])
            n = self.counts.get(key, 0)
            if n >= limit:
                return False
            self.counts[key] = n + 1
            return True
        if "set sent_at = now()" in sql:
            self.sent_ids.append(int(params[0]))
            return None
        if "set attempts =" in sql:
            self.failed_ids.append(int(params[0]))
            return None
        if "delete from push_devices" in sql:
            self.deleted_tokens.extend(params[0])
            return None
        return None


def test_types_1_to_3_copy_and_per_user_caps() -> None:
    db = _FakeDb(
        dog=("Biscuit", "owner-1", "tdr1v", "Indiranagar"),
        cell_rows=[("u1", "tok-u1a"), ("u1", "tok-u1b"), ("u2", "tok-u2")],
        owner_tokens=["tok-own"],
    )
    sender = _FakeSender()
    n = SupabaseNotifier(db, sender)

    for _ in range(3):
        n.dog_added("d1")
    added = [s for s in sender.sent if s[1].kind == NEAR_NEW]
    assert len(added) == 2
    assert added[0][1].title == "New page in Indiranagar"
    assert added[0][1].body == "Someone added Biscuit near your area. Say hi when you pass by."

    for _ in range(4):
        n.dog_picked("d1")
    seen = [s for s in sender.sent if s[1].kind == NEAR_SEEN]
    scanned = [s for s in sender.sent if s[1].kind == DOG_SCANNED]
    assert len(seen) == 2
    assert seen[0][1].title == "Biscuit was seen nearby"
    assert seen[0][1].body == "Another neighbour spotted Biscuit in your area today."
    assert len(scanned) == 3
    assert scanned[0][1].title == "Someone met Biscuit"
    assert scanned[0][1].body == "A neighbour checked in on Biscuit’s page."
    assert "owner" not in scanned[0][1].body.lower()


def test_drain_queue_dog_note_and_note_reply_caps() -> None:
    rows = [
        (1, DOG_NOTE, "u-own", "d-kalu", {"dogName": "Kalu", "snippet": "Fed outside gate."}),
        (2, DOG_NOTE, "u-own", "d-kalu", {"dogName": "Kalu", "snippet": "Second note."}),
        (3, DOG_NOTE, "u-own", "d-kalu", {"dogName": "Kalu", "snippet": "Third note."}),
        (4, DOG_NOTE, "u-own", "d-kalu", {"dogName": "Kalu", "snippet": "Fourth note."}),
        (5, NOTE_REPLY, "u-c1", "d-kalu", {"dogName": "Kalu"}),
        (6, NOTE_REPLY, "u-c1", "d-kalu", {"dogName": "Kalu"}),
    ]
    db = _FakeDb(
        queue_rows=rows,
        comment_tokens={"u-own": ["tok-own"], "u-c1": ["tok-c1"]},
    )
    sender = _FakeSender()
    sent = drain_queue(db, sender)
    assert sent == 4  # 3 dogNote + 1 noteReply
    assert db.sent_ids == [1, 2, 3, 4, 5, 6]
    notes = [s[1] for s in sender.sent if s[1].kind == DOG_NOTE]
    replies = [s[1] for s in sender.sent if s[1].kind == NOTE_REPLY]
    assert len(notes) == 3
    assert notes[0].title == "New note on Kalu"
    assert notes[0].body == "“Fed outside gate.”"
    assert notes[0].data == {"type": DOG_NOTE, "dogId": "d-kalu"}
    assert len(replies) == 1
    assert replies[0].title == "Update on Kalu"
    assert replies[0].body == "Someone added a new note after yours."


def test_push_route_payload_for_recap() -> None:
    p = Push("weeklyRecap", "", "Your street this week", "4 dogs spotted.", route="/you")
    assert p.data == {"type": "weeklyRecap", "route": "/you"}
    assert p.channel == "weekly"
