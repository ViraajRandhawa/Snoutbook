"""Unit tests for M3 PR 1 (types 1–5 push wording, per-user caps, queue drain)."""

from __future__ import annotations

import datetime as dt
import time
from typing import Any

import httpx
import pytest

from app.admin.push import (
    CHECK_IN,
    DOG_NOTE,
    DOG_SCANNED,
    IST,
    NEAR_NEW,
    NEAR_SEEN,
    NOTE_REPLY,
    WEEKLY_RECAP,
    Push,
)
from app.admin.supa.push import (
    ApnsSender,
    PushNotSent,
    SupabaseNotifier,
    drain_queue,
    next_allowed_ist,
)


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
        self.notes: dict[str, str] = {}
        self.counts: dict[str, int] = {}
        self.sent_ids: list[int] = []
        self.failed_ids: list[int] = []
        self.deferred: list[tuple[int, dt.datetime]] = []
        self.deleted_tokens: list[str] = []

    def all(self, sql: str, params: tuple[Any, ...] = ()) -> list[tuple[Any, ...]]:
        if "from dogs d" in sql:
            return [self.dog] if self.dog else []
        if "from push_cells c" in sql:
            return self.cell_rows
        if "and dog_scanned" in sql:
            return [(t,) for t in self.owner_tokens]
        if "from push_queue" in sql:
            # A row's 6th value: the tries it already had.
            return [r if len(r) > 5 else (*r, 0) for r in self.queue_rows]
        if "and comments and" in sql or "and weekly and" in sql:
            return [(t,) for t in self.comment_tokens.get(str(params[0]), [])]
        return []

    def one(self, sql: str, params: tuple[Any, ...] = ()) -> Any:
        if "from comments" in sql:
            return self.notes.get(str(params[0]))
        if "public.push_take" in sql:
            key, limit = str(params[0]), int(params[1])
            n = self.counts.get(key, 0)
            if n >= limit:
                return False
            self.counts[key] = n + 1
            return True
        if "set not_before =" in sql:
            self.deferred.append((int(params[1]), params[0]))
            return None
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


@pytest.mark.parametrize(
    ("area", "title"),
    [
        ("Sector 17, Chandigarh 160017", "New page in Sector 17, Chandigarh 160017"),
        ("St. Mark's Road", "New page in St. Mark's Road"),
        ("M.G.Road", "New page in M.G.Road"),
        ("Dr.Ambedkar Nagar", "New page in Dr.Ambedkar Nagar"),
        ("Block 12, 3rd Cross, HSR 560102", "New page in Block 12, 3rd Cross, HSR 560102"),
        ("Fuck you lane", "New page near you"),
        ("Win cash, call 98765 43210", "New page near you"),
        ("Win cash 98765.43210", "New page near you"),
        ("(98765) 43210", "New page near you"),
        ("98765 - 43210", "New page near you"),
        ("+91 (98765) 43 210", "New page near you"),
        ("free-dogs.example.com", "New page near you"),
        ("www.example", "New page near you"),
        ("FreeDogs.IN", "New page near you"),
        ("write to a@example", "New page near you"),
    ],
)
def test_an_area_that_is_not_a_place_name_is_left_out(area: str, title: str) -> None:
    db = _FakeDb(dog=("Biscuit", "owner-1", "tdr1v", area), cell_rows=[("u1", "tok-u1")])
    sender = _FakeSender()
    SupabaseNotifier(db, sender).dog_added("d1")
    assert [s[1].title for s in sender.sent] == [title]

    where = title.removeprefix("New page ").replace("in ", "near ", 1)
    db = _FakeDb(
        queue_rows=[(1, WEEKLY_RECAP, "u1", None, {"spotted": 2, "added": 0, "area": area})],
        comment_tokens={"u1": ["tok-u1"]},
    )
    drain_queue(db, sender, now=dt.datetime(2026, 12, 21, 10, 0, tzinfo=IST))
    assert sender.sent[-1][1].body == f"2 dogs spotted {where}."


def test_a_note_the_word_filter_refuses_is_not_quoted() -> None:
    db = _FakeDb(
        queue_rows=[(1, DOG_NOTE, "u-own", "d1", {"dogName": "Kalu", "commentId": "c1"})],
        comment_tokens={"u-own": ["tok-own"]},
    )
    db.notes = {"c1": "you are a bastard"}
    sender = _FakeSender()
    assert drain_queue(db, sender) == 1
    assert sender.sent[0][1].body == "Someone left a note on Kalu’s page."


def test_when_nothing_goes_out_the_rest_keep_their_tries() -> None:
    class Down(_FakeSender):
        def to_tokens(self, tokens: list[str], push: Push) -> list[str]:
            raise PushNotSent("503 ServiceUnavailable", [])

    rows = [(i, NOTE_REPLY, f"u{i}", "d1", {"dogName": "Kalu"}) for i in range(1, 21)]
    db = _FakeDb(queue_rows=rows, comment_tokens={f"u{i}": [f"tok-{i}"] for i in range(1, 21)})
    assert drain_queue(db, Down()) == 0
    assert db.failed_ids == [1, 2, 3, 4, 5]  # those had a try; the other fifteen did not


def test_a_run_that_takes_too_long_leaves_the_rest_for_the_next() -> None:
    rows = [(1, NOTE_REPLY, "u1", "d1", {"dogName": "Kalu"})]
    db = _FakeDb(queue_rows=rows, comment_tokens={"u1": ["tok-u1"]})
    assert drain_queue(db, _FakeSender(), budget=-1) == 0
    assert db.sent_ids == [] and db.failed_ids == []


def test_nobody_is_told_about_their_own_pick_or_their_own_new_dog() -> None:
    db = _FakeDb(
        dog=("Biscuit", "owner-1", "tdr1v", "Indiranagar"),
        cell_rows=[("owner-1", "tok-own"), ("picker", "tok-picker"), ("u2", "tok-u2")],
    )
    sender = _FakeSender()
    n = SupabaseNotifier(db, sender)

    n.dog_added("d1")
    assert sender.sent[-1][0] == ["tok-picker", "tok-u2"]  # not the person who added it

    n.dog_picked("d1", by="picker")
    assert [t for t, p in sender.sent if p.kind == NEAR_SEEN] == [["tok-own", "tok-u2"]]


def _apns(handler: Any) -> ApnsSender:
    sender = ApnsSender(
        "", "KID", "TEAM", "t", client=httpx.Client(transport=httpx.MockTransport(handler))
    )
    sender._jwt = ("token", time.time())  # signing has its own test
    return sender


@pytest.mark.parametrize("failure", ["offline", "503"])
def test_a_queued_push_that_did_not_go_out_is_tried_again(failure: str) -> None:
    up = False

    def handler(request: httpx.Request) -> httpx.Response:
        if up:
            return httpx.Response(200)
        if failure == "offline":
            raise httpx.ConnectError("no network")
        return httpx.Response(503, json={"reason": "ServiceUnavailable"})

    now = dt.datetime(2026, 12, 21, 6, 0, tzinfo=dt.UTC)  # 11:30 in India
    recap = (1, WEEKLY_RECAP, "u1", None, {"spotted": 2})
    db = _FakeDb(queue_rows=[recap], comment_tokens={"u1": ["tok"]})
    sender = _apns(handler)
    assert drain_queue(db, sender, now=now) == 0
    assert (db.sent_ids, db.failed_ids) == ([], [1])

    up = True
    db.queue_rows = [(*recap, 1)]  # the next sweep reads it with one try behind it
    assert drain_queue(db, sender, now=now) == 1  # its once-a-week turn is still its own
    assert db.sent_ids == [1]


def test_a_phone_out_of_reach_does_not_cost_the_owner_theirs() -> None:
    def handler(request: httpx.Request) -> httpx.Response:
        token = request.url.path.rsplit("/", 1)[1]
        return httpx.Response({"tok-own": 200, "tok-gone": 410}.get(token, 503))

    asked: list[str] = []

    def seen(request: httpx.Request) -> httpx.Response:
        asked.append(request.url.path.rsplit("/", 1)[1])
        return handler(request)

    db = _FakeDb(
        dog=("Biscuit", "owner-1", "tdr1v", None),
        cell_rows=[("u2", "tok-u2"), ("u2", "tok-gone")],
        owner_tokens=["tok-own"],
    )
    SupabaseNotifier(db, _apns(seen)).dog_picked("d1", by="picker")
    assert asked == ["tok-u2", "tok-gone", "tok-own"]
    assert db.deleted_tokens == ["tok-gone"]


def test_a_push_that_reached_one_phone_is_not_sent_twice() -> None:
    def handler(request: httpx.Request) -> httpx.Response:
        return httpx.Response(200 if request.url.path.endswith("/good") else 503)

    assert _apns(handler).to_tokens(["bad", "good"], Push(DOG_NOTE, "d1", "t", "b")) == []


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


def test_a_queued_note_is_read_when_it_is_sent() -> None:
    rows = [
        (1, DOG_NOTE, "u-own", "d-kalu", {"dogName": "Kalu", "commentId": "c-gone"}),
        (2, DOG_NOTE, "u-own", "d-kalu", {"dogName": "Kalu", "commentId": "c-1"}),
    ]
    db = _FakeDb(queue_rows=rows, comment_tokens={"u-own": ["tok-own"]})
    db.notes = {"c-1": "Asleep by the gate."}
    sender = _FakeSender()
    assert drain_queue(db, sender) == 1
    assert [s[1].body for s in sender.sent] == ["“Asleep by the gate.”"]
    assert db.sent_ids == [1, 2]  # the deleted note's row is done, not tried again
    assert db.counts == {f"{DOG_NOTE}_d-kalu": 1}  # and used up no push


def test_push_route_payload_for_recap() -> None:
    p = Push("weeklyRecap", "", "Your street this week", "4 dogs spotted.", route="/you")
    assert p.data == {"type": "weeklyRecap", "route": "/you"}
    assert p.channel == "weekly"


def test_quiet_hours_ist() -> None:
    # 22:00 IST -> next day 08:30 IST
    night = dt.datetime(2026, 12, 19, 22, 0, tzinfo=IST)
    defer = next_allowed_ist(night)
    assert defer is not None
    assert defer.astimezone(IST) == dt.datetime(2026, 12, 20, 8, 30, tzinfo=IST)

    # 07:15 IST -> same day 08:30 IST
    morning = dt.datetime(2026, 12, 20, 7, 15, tzinfo=IST)
    defer2 = next_allowed_ist(morning)
    assert defer2 is not None
    assert defer2.astimezone(IST) == dt.datetime(2026, 12, 20, 8, 30, tzinfo=IST)

    # 10:00 IST -> allowed immediately
    day = dt.datetime(2026, 12, 21, 10, 0, tzinfo=IST)
    assert next_allowed_ist(day) is None


def test_drain_queue_weekly_types_and_quiet_hours() -> None:
    rows = [
        (10, CHECK_IN, "u-w1", "d-bis", {"dogName": "Biscuit"}),
        (11, CHECK_IN, "u-w1", "d-milo", {"dogName": "Milo"}),
        (12, WEEKLY_RECAP, "u-w1", None, {"spotted": 4, "added": 1, "area": "Indiranagar"}),
        (13, WEEKLY_RECAP, "u-w2", None, {"spotted": 0, "added": 0, "area": "Indiranagar"}),
    ]
    # During quiet hours: all non-urgent rows are deferred, none sent.
    db_night = _FakeDb(queue_rows=rows, comment_tokens={"u-w1": ["tok-w1"], "u-w2": ["tok-w2"]})
    sender_night = _FakeSender()
    night = dt.datetime(2026, 12, 20, 23, 0, tzinfo=IST)
    assert drain_queue(db_night, sender_night, now=night) == 0
    assert len(db_night.deferred) == 4
    assert sender_night.sent == []

    # At 10:00 IST: 1 checkIn (user weekly cap) + 1 non-empty weeklyRecap -> /you.
    db_day = _FakeDb(queue_rows=rows, comment_tokens={"u-w1": ["tok-w1"], "u-w2": ["tok-w2"]})
    sender_day = _FakeSender()
    day = dt.datetime(2026, 12, 21, 10, 0, tzinfo=IST)
    assert drain_queue(db_day, sender_day, now=day) == 2
    assert db_day.sent_ids == [10, 11, 12, 13]
    checkin = next(s[1] for s in sender_day.sent if s[1].kind == CHECK_IN)
    recap = next(s[1] for s in sender_day.sent if s[1].kind == WEEKLY_RECAP)
    assert checkin.title == "How is Biscuit doing?"
    assert "2 weeks" in checkin.body
    assert recap.title == "Your street this week"
    assert recap.body == "4 dogs spotted and 1 new page added near Indiranagar."
    assert recap.data == {"type": WEEKLY_RECAP, "route": "/you"}
