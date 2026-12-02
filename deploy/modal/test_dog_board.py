"""The dog board (ADR-0044): an area pick counts its dog once per person per day,
and says how many others picked it this week. On the in-memory Firestore."""

from __future__ import annotations

import datetime as dt

from scoreboard import area_picked, picked, record_dog_scan
from test_pack_board import NOW, _dog
from test_purge_deleted import FakeDB

DAY = dt.timedelta(days=1)


def _area_pick(db: FakeDB, scan_id: str, uid: str, dog: str, **over: object) -> None:
    base = {
        "confirmerUid": uid,
        "dogId": dog,
        "answer": "yes",
        "status": "pending",
        "pick": {"shownCount": 4, "modelId": None, "topScore": None},
        "scan": {"score": None, "rank": None},
    }
    db.docs[f"scanConfirmations/{scan_id}"] = base | over


def test_an_area_pick_is_its_own_stored_pick_without_a_score() -> None:
    db = FakeDB()
    assert not area_picked(db, "u-a", "d1", "s1")
    _area_pick(db, "s1", "u-a", "d1")
    assert area_picked(db, "u-a", "d1", "s1")
    assert not picked(db, "u-a", "d1", "s1", 0.97)  # never a round-6 pick
    assert not area_picked(db, "u-b", "d1", "s1")
    assert not area_picked(db, "u-a", "d2", "s1")
    for broken in (
        {"answer": "none"},
        {"pick": None},
        {"pick": {"modelId": "m1"}},
        {"scan": {"score": 0.6}},
    ):
        _area_pick(db, "s1", "u-a", "d1", **broken)
        assert not area_picked(db, "u-a", "d1", "s1"), broken


def test_a_pick_counts_once_a_day_and_tells_how_many_others_this_week() -> None:
    db = FakeDB()
    _dog(db, "d1")
    first = record_dog_scan(db, "u-a", "d1", now=NOW)
    assert first is not None and (first.week_pickers, first.first_this_week) == (0, True)
    assert record_dog_scan(db, "u-a", "d1", now=NOW + dt.timedelta(hours=1)) is None
    second = record_dog_scan(db, "u-b", "d1", now=NOW)
    assert second is not None and (second.week_pickers, second.first_this_week) == (1, False)
    again = record_dog_scan(db, "u-a", "d1", now=NOW + DAY)  # Sunday, same week
    assert again is not None and again.week_pickers == 1
    s = db.docs["dogScores/d1"]
    assert (s["scans"], s["weekScans"], s["weekKey"]) == (3, 3, "2026-W47")
    assert (s["name"], s["kind"]) == ("Moti", "street")
    assert db.docs["dogScanDays/d1_u-a"]["day"] == "2026-11-22"


def test_a_new_week_starts_the_dogs_week_from_zero() -> None:
    db = FakeDB()
    _dog(db, "d1")
    record_dog_scan(db, "u-a", "d1", now=NOW)
    later = record_dog_scan(db, "u-b", "d1", now=NOW + 2 * DAY)  # Monday
    assert later is not None and later.first_this_week
    s = db.docs["dogScores/d1"]
    assert (s["scans"], s["weekScans"], s["weekKey"]) == (2, 1, "2026-W48")


def test_your_own_an_archived_or_a_missing_dog_counts_nothing() -> None:
    db = FakeDB()
    _dog(db, "d1")
    _dog(db, "d2", status="archived")
    assert record_dog_scan(db, "u-owner", "d1", now=NOW) is None
    assert record_dog_scan(db, "u-a", "d2", now=NOW) is None
    assert record_dog_scan(db, "u-a", "gone", now=NOW) is None
    assert not any(p.startswith("dogScores/") for p in db.docs)


def test_a_pet_is_listed_as_a_pet_by_name_only() -> None:
    db = FakeDB()
    db.put("dogs/p1", name="Bruno", status="active", registeredBy="u-owner", kind="pet",
           approxLocation={"geohash": "tdr1yxyz"})
    record_dog_scan(db, "u-a", "p1", now=NOW)
    assert set(db.docs["dogScores/p1"]) == {"scans", "weekKey", "weekScans", "name", "kind",
                                            "updatedAt"}
    assert db.docs["dogScores/p1"]["kind"] == "pet"
