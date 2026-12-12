"""Push notifications (ADR-0044) on the in-memory Firestore: who gets told, the
once-a-day limits, the owner's switch, and dead tokens. The routes' side (which
scans and photos trigger a push) is in ai-service/tests."""

from __future__ import annotations

import datetime as dt
from typing import Any

import pytest
from push import DELETE_FIELD, Push, dog_added, dog_picked, pin_cell, token_field
from test_purge_deleted import FakeBatch, FakeDB

NOW = dt.datetime(2026, 11, 21, 6, 30, tzinfo=dt.UTC)  # 12:00 IST
TOK = "fA1b:APA91b-x_y"  # FCM tokens carry ':' and '-'


class PushDB(FakeDB):
    """FakeDB plus the SDK's quoted field paths and DELETE_FIELD on update."""

    def batch(self) -> FakeBatch:
        batch = super().batch()
        commit = batch.commit

        def commit_with_deletes() -> None:
            for i, (kind, path, data) in enumerate(batch.ops):
                if kind == "update" and DELETE_FIELD in data.values():
                    doc = dict(self.docs[path])
                    tokens = dict(doc["tokens"])
                    for key in data:
                        tokens.pop(key.removeprefix("tokens.").strip("`"), None)
                    batch.ops[i] = ("set", path, {**doc, "tokens": tokens})
            commit()

        batch.commit = commit_with_deletes  # type: ignore[method-assign]
        return batch


class FakeSender:
    def __init__(self, dead: tuple[str, ...] = ()) -> None:
        self.topics: list[tuple[str, Push]] = []
        self.tokens: list[tuple[list[str], Push]] = []
        self.dead = dead

    def to_topic(self, topic: str, push: Push) -> None:
        self.topics.append((topic, push))

    def to_tokens(self, tokens: list[str], push: Push) -> list[str]:
        self.tokens.append((tokens, push))
        return [t for t in tokens if t in self.dead]


def world(*, pin: str | None = "tdr1wxyz", dog_scanned: bool | None = True) -> PushDB:
    db = PushDB()
    db.put("dogs/d1", name=" Bruno ", status="active", registeredBy="u-owner")
    if pin is not None:
        db.put("mapPins/d1", cell=pin, kind="street", name="Bruno")
    if dog_scanned is not None:
        db.put(
            "pushTokens/u-owner",
            dogScanned=dog_scanned,
            tokens={TOK: {"platform": "android", "at": NOW}, "t2": {"platform": "ios"}},
        )
    return db


# --- new dog nearby -------------------------------------------------------------


def test_a_new_dog_is_announced_to_its_pins_cell_only() -> None:
    db, sender = world(), FakeSender()
    assert dog_added(db, sender, "d1") == "nearNew_tdr1w"
    ((topic, push),) = sender.topics
    assert topic == "nearNew_tdr1w" and push.data == {"type": "nearNew", "dogId": "d1"}
    assert push.channel == "nearby" and "Bruno" in push.body
    assert sender.tokens == []  # nobody's own devices


@pytest.mark.parametrize(
    "pin", [None, "", "tdr1", "TDR1W", "tdr1a"]
)  # no pin, or no cell
def test_a_dog_without_a_usable_pin_is_never_announced_by_place(
    pin: str | None,
) -> None:
    db, sender = world(pin=pin), FakeSender()
    if pin is not None:
        db.docs["mapPins/d1"]["cell"] = pin
    assert dog_added(db, sender, "d1") is None
    assert sender.topics == []


@pytest.mark.parametrize("change", [{"status": "deleted"}, {"archivedAt": NOW}])
def test_a_gone_dog_is_never_announced(change: dict[str, Any]) -> None:
    db, sender = world(), FakeSender()
    db.docs["dogs/d1"].update(change)
    assert dog_added(db, sender, "d1") is None
    assert dog_picked(db, sender, "d1", now=NOW) == []
    assert sender.topics == [] and sender.tokens == []


def test_the_cell_is_the_pins_first_five_characters() -> None:
    db = world(pin="tdr1wxyz")
    assert pin_cell(db, "d1") == "tdr1w"
    assert pin_cell(db, "nope") is None


# --- a counted pick ---------------------------------------------------------------


def test_a_pick_tells_the_cell_and_the_owner() -> None:
    db, sender = world(), FakeSender()
    assert dog_picked(db, sender, "d1", now=NOW) == ["nearSeen_tdr1w", "dogScanned"]
    ((topic, seen),) = sender.topics
    assert (
        seen.title == "Bruno was spotted near you" and seen.data["type"] == "nearSeen"
    )
    ((tokens, mine),) = sender.tokens
    assert tokens == sorted([TOK, "t2"]) and mine.channel == "dogs"
    assert mine.data == {"type": "dogScanned", "dogId": "d1"}


def test_each_is_once_a_day_india_time() -> None:
    db, sender = world(), FakeSender()
    dog_picked(db, sender, "d1", now=NOW)
    assert (
        dog_picked(db, sender, "d1", now=NOW + dt.timedelta(hours=11)) == []
    )  # 23:00 IST
    next_day = NOW + dt.timedelta(hours=12)  # 00:00 IST
    assert dog_picked(db, sender, "d1", now=next_day) == [
        "nearSeen_tdr1w",
        "dogScanned",
    ]


def test_the_cell_limit_is_per_cell_not_per_dog() -> None:
    db, sender = world(), FakeSender()
    db.put("dogs/d2", name="Moti", status="active", registeredBy="u-other")
    db.put("mapPins/d2", cell="tdr1wabc")
    dog_picked(db, sender, "d1", now=NOW)
    assert (
        dog_picked(db, sender, "d2", now=NOW) == []
    )  # same cell today, other owner has no tokens


@pytest.mark.parametrize("dog_scanned", [False, None])
def test_the_owner_is_told_only_with_their_switch_on(dog_scanned: bool | None) -> None:
    db, sender = world(dog_scanned=dog_scanned), FakeSender()
    assert dog_picked(db, sender, "d1", now=NOW) == ["nearSeen_tdr1w"]
    assert sender.tokens == []
    assert (
        "pushLimits/dogScanned_d1" not in db.docs
    )  # an unsent push keeps the day's slot


def test_a_pet_off_the_map_tells_only_its_owner() -> None:
    db, sender = world(pin=None), FakeSender()
    assert dog_picked(db, sender, "d1", now=NOW) == ["dogScanned"]
    assert sender.topics == []


def test_dead_tokens_are_removed_and_live_ones_kept() -> None:
    db, sender = world(), FakeSender(dead=(TOK,))
    dog_picked(db, sender, "d1", now=NOW)
    assert list(db.docs["pushTokens/u-owner"]["tokens"]) == ["t2"]
    assert db.docs["pushTokens/u-owner"]["dogScanned"] is True


def test_token_field_paths_quote_what_firestore_cannot_read_bare() -> None:
    assert token_field("abc_1") == "tokens.abc_1"
    assert token_field(TOK) == "tokens.`fA1b:APA91b-x_y`"
    assert token_field("a`b\\c") == "tokens.`a\\`b\\\\c`"


# --- new dog nearby: the area's daily limit and the name filter -------------------


def test_an_area_hears_of_at_most_three_new_dogs_a_day() -> None:
    db, sender = world(), FakeSender()
    for i in range(5):
        db.docs[f"dogs/n{i}"] = dict(db.docs["dogs/d1"])
        db.docs[f"mapPins/n{i}"] = dict(db.docs["mapPins/d1"])
    sent = [dog_added(db, sender, f"n{i}", now=NOW) for i in range(5)]
    assert sent == ["nearNew_tdr1w"] * 3 + [None, None]
    assert len(sender.topics) == 3
    assert dog_added(db, sender, "n4", now=NOW + dt.timedelta(days=1)) == "nearNew_tdr1w"


@pytest.mark.parametrize("name", ["Bitch", "f u c k face", "Chutiya", "   "])
def test_a_rude_or_blank_name_never_reaches_a_lock_screen(name: str) -> None:
    db, sender = world(), FakeSender()
    db.docs["dogs/d1"]["name"] = name
    assert dog_added(db, sender, "d1", now=NOW) == "nearNew_tdr1w"
    ((_, push),) = sender.topics
    assert push.body == "Say hello when you meet them."
    assert dog_picked(db, sender, "d1", now=NOW)
    assert all("A dog" in p.body or "A dog" in p.title for _, p in sender.tokens)
