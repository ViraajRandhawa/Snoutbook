"""The dog board (ADR-0044): an area pick counts its dog once per person per day,
and says how many others picked it this week. On the in-memory Firestore."""

from __future__ import annotations

import datetime as dt

from recount_scores import recount_scores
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


# --- nightly upkeep (recount_scores) -------------------------------------------


def _board(db: FakeDB) -> None:
    """Three counted dogs, two pickers, and old and new scan days and limits."""
    for dog in ("d1", "d2", "d3"):
        _dog(db, dog)
    for uid in ("u-a", "u-b"):
        record_dog_scan(db, uid, "d1", now=NOW)
    record_dog_scan(db, "u-a", "d2", now=NOW)
    record_dog_scan(db, "u-a", "d3", now=NOW - 9 * DAY)
    db.put("pushLimits/nearSeen_tdr1w", day="x", at=NOW - 3 * DAY)
    db.put("pushLimits/dogScanned_d1", day="y", at=NOW - DAY)


def test_the_upkeep_of_an_untouched_dog_board_writes_nothing_but_old_days() -> None:
    db = FakeDB()
    _board(db)
    scores = {p: d for p, d in db.docs.items() if p.startswith("dogScores/")}
    report = recount_scores(db, now=NOW, dry_run=False)
    assert (report.dogs, report.dogs_changed, report.dogs_deleted) == (3, 0, 0)
    assert {p: d for p, d in db.docs.items() if p.startswith("dogScores/")} == scores
    # Days older than a week and limits older than two days go; the rest stay.
    assert (report.scan_days_pruned, report.push_limits_pruned) == (1, 1)
    assert sorted(p for p in db.docs if p.startswith(("dogScanDays/", "pushLimits/"))) == [
        "dogScanDays/d1_u-a", "dogScanDays/d1_u-b", "dogScanDays/d2_u-a",
        "pushLimits/dogScanned_d1",
    ]
    # Tomorrow's pick still sees this week's other picker.
    assert record_dog_scan(db, "u-a", "d1", now=NOW + DAY).week_pickers == 1


def test_a_dog_score_follows_its_name_and_kind_and_keeps_its_counts() -> None:
    db = FakeDB()
    _board(db)
    db.docs["dogs/d1"] |= {"name": "Moti Jr.", "kind": "pet"}
    report = recount_scores(db, now=NOW + DAY, dry_run=False)
    assert report.dogs_changed == 1
    d1 = db.docs["dogScores/d1"]
    assert (d1["name"], d1["kind"], d1["scans"], d1["weekScans"]) == ("Moti Jr.", "pet", 2, 2)
    assert recount_scores(db, now=NOW + DAY, dry_run=False).dogs_changed == 0


def test_archived_and_gone_dogs_leave_the_dog_board() -> None:
    db = FakeDB()
    _board(db)
    db.docs["dogs/d1"]["archivedAt"] = NOW
    db.docs["dogs/d2"]["status"] = "deleted"
    del db.docs["dogs/d3"]
    report = recount_scores(db, now=NOW, dry_run=False)
    assert report.dogs_deleted == 3
    assert not [p for p in db.docs if p.startswith("dogScores/")]


def test_a_dry_run_upkeep_counts_and_writes_nothing() -> None:
    db = FakeDB()
    _board(db)
    db.docs["dogs/d2"]["name"] = "Kaju"
    before = {p: dict(d) for p, d in db.docs.items()}
    report = recount_scores(db, now=NOW, dry_run=True)
    assert (report.dogs_changed, report.scan_days_pruned, report.push_limits_pruned) == (1, 1, 1)
    assert db.docs == before
