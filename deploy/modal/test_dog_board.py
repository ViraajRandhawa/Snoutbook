"""The dog board (ADR-0044): an area pick counts its dog once per person per day,
and says how many others picked it this week. On the in-memory Firestore."""

from __future__ import annotations

import datetime as dt

import pytest

from recount_scores import recount_scores
from scoreboard import (
    area_picked,
    close_offer,
    find_offer,
    offer,
    picked,
    record_dog_scan,
    record_meet,
    undo_pick,
)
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


# --- "Not {name}?" (round 8) -----------------------------------------------------

MIN = dt.timedelta(minutes=1)
SEC = dt.timedelta(seconds=1)


def _counted_pick(db: FakeDB, scan_id: str, uid: str, dog: str, at: dt.datetime) -> None:
    """What a counted area pick leaves: the stored pick, its quota, the meet and the
    dog board count (the route's order), the offer closed. The scan's receipt keeps
    the first scan's time."""
    db.docs.setdefault(f"scanReceipts/{scan_id}", {"createdAt": at})
    _area_pick(db, scan_id, uid, dog, ownerUid="u-owner", createdAt=at)
    db.put(f"confirmQuota/{uid}", day="2026-11-21", count=3, last=scan_id)
    record_meet(db, uid, dog, "u-owner", scan_id=scan_id, now=at)
    record_dog_scan(db, uid, dog, scan_id=scan_id, now=at)
    close_offer(db, uid)


def _named(db: FakeDB) -> None:
    for uid in ("u-a", "u-b", "u-owner"):
        db.put(f"users/{uid}", displayName=f"Person {uid[-1]}")


def test_not_name_takes_back_the_pick_and_everything_it_counted() -> None:
    db = FakeDB()
    _dog(db, "d1")
    _named(db)
    _counted_pick(db, "s1", "u-a", "d1", NOW)
    assert db.docs["scores/u-a"]["points"] == 15 and db.docs["scores/u-owner"]["points"] == 3

    undo = undo_pick(db, "u-a", "s1", now=NOW + 5 * MIN)
    assert undo is not None and (undo.dog_id, undo.points) == ("d1", 15)
    assert "scanConfirmations/s1" not in db.docs and "meets/u-a_d1" not in db.docs
    me, owner = db.docs["scores/u-a"], db.docs["scores/u-owner"]
    assert (me["points"], me["met"], me["weekPoints"], me["weekMet"]) == (0, 0, 0, 0)
    assert (owner["points"], owner["weekPoints"]) == (0, 0)
    assert me["name"] == "Person a"  # the row keeps its name
    assert "dogScanDays/d1_u-a" not in db.docs
    s = db.docs["dogScores/d1"]
    assert (s["scans"], s["weekScans"]) == (0, 0)
    assert db.docs["confirmQuota/u-a"]["count"] == 2  # the day's confirmation back
    found = find_offer(db, "u-a", "any", now=NOW + 6 * MIN)
    assert found is not None and found.scan_id == "s1"

    # Picked again from the same scan, it counts as the first pick did.
    _counted_pick(db, "s1", "u-a", "d1", NOW + 6 * MIN)
    assert db.docs["meets/u-a_d1"]["first"] is True
    assert db.docs["scores/u-a"]["points"] == 15
    assert db.docs["dogScores/d1"]["scans"] == 1


def test_not_name_puts_back_the_dog_marks_earlier_day() -> None:
    db = FakeDB()
    _dog(db, "d1")
    _named(db)
    record_dog_scan(db, "u-a", "d1", scan_id="s0", now=NOW - DAY)  # Friday
    yesterday = dict(db.docs["dogScanDays/d1_u-a"])
    _counted_pick(db, "s1", "u-a", "d1", NOW)
    assert db.docs["dogScanDays/d1_u-a"]["prev"]["day"] == "2026-11-20"
    assert undo_pick(db, "u-a", "s1", now=NOW + MIN) is not None
    mark = db.docs["dogScanDays/d1_u-a"]
    assert mark == {k: v for k, v in yesterday.items() if k != "scanId"}
    s = db.docs["dogScores/d1"]
    assert (s["scans"], s["weekScans"]) == (1, 1)


def test_not_name_on_a_dog_met_before_keeps_that_meet() -> None:
    db = FakeDB()
    _dog(db, "d1")
    _named(db)
    record_meet(db, "u-a", "d1", "u-owner", scan_id="s0", now=NOW - DAY)
    _counted_pick(db, "s1", "u-a", "d1", NOW)  # met before: no new meet
    before = db.docs["scores/u-a"]["points"]
    undo = undo_pick(db, "u-a", "s1", now=NOW + MIN)
    assert undo is not None and undo.points == 0
    assert db.docs["meets/u-a_d1"]["scanId"] == "s0"
    assert db.docs["scores/u-a"]["points"] == before == 15
    assert db.docs["dogScores/d1"]["scans"] == 0


def test_a_score_taken_back_never_goes_below_zero() -> None:
    db = FakeDB()
    _dog(db, "d1")
    _named(db)
    _counted_pick(db, "s1", "u-a", "d1", NOW)
    db.docs["scores/u-a"]["points"] = 4  # a recount in between: never below 0
    assert undo_pick(db, "u-a", "s1", now=NOW + MIN) is not None
    assert db.docs["scores/u-a"]["points"] == 0


def test_not_name_in_a_new_week_leaves_the_new_weeks_numbers_alone() -> None:
    db = FakeDB()
    _dog(db, "d1")
    _named(db)
    sunday_late = dt.datetime(2026, 11, 22, 18, 25, tzinfo=dt.UTC)  # 23:55 IST
    _counted_pick(db, "s1", "u-a", "d1", sunday_late)
    monday = sunday_late + 6 * MIN
    db.docs["scores/u-a"].update(weekKey="2026-W48", weekPoints=7, weekMet=1)
    assert undo_pick(db, "u-a", "s1", now=monday) is not None
    me = db.docs["scores/u-a"]
    assert (me["points"], me["weekPoints"], me["weekMet"]) == (0, 7, 1)


def test_not_name_reopens_the_offer_only_for_the_rest_of_its_ten_minutes() -> None:
    db = FakeDB()
    _dog(db, "d1")
    _named(db)
    _counted_pick(db, "s1", "u-a", "d1", NOW)
    assert undo_pick(db, "u-a", "s1", now=NOW + 5 * MIN) is not None
    assert db.docs["pendingMeets/u-a"]["at"] == NOW  # the scan's time, not the undo's
    assert find_offer(db, "u-a", "any", now=NOW + 9 * MIN) is not None
    assert find_offer(db, "u-a", "any", now=NOW + 11 * MIN) is None
    # Pick, undo, pick, undo never keeps the scan open past its first ten minutes.
    _counted_pick(db, "s1", "u-a", "d1", NOW + 9 * MIN)
    assert undo_pick(db, "u-a", "s1", now=NOW + 9 * MIN + SEC * 30) is not None
    assert db.docs["pendingMeets/u-a"]["at"] == NOW
    _counted_pick(db, "s1", "u-a", "d1", NOW + 9 * MIN + SEC * 50)
    assert undo_pick(db, "u-a", "s1", now=NOW + 11 * MIN) is not None
    assert "pendingMeets/u-a" not in db.docs  # past the ten minutes: nothing to reopen


def test_not_name_leaves_a_newer_scans_offer_alone() -> None:
    db = FakeDB()
    _dog(db, "d1")
    _named(db)
    _counted_pick(db, "s1", "u-a", "d1", NOW)
    offer(db, "u-a", [], "s2", now=NOW + 2 * MIN)  # scanned again
    assert undo_pick(db, "u-a", "s1", now=NOW + 3 * MIN) is not None
    assert db.docs["pendingMeets/u-a"] == {"dogIds": [], "at": NOW + 2 * MIN, "scanId": "s2"}
    found = find_offer(db, "u-a", "any", now=NOW + 4 * MIN)
    assert found is not None and found.scan_id == "s2"


def test_not_name_twice_takes_back_once() -> None:
    db = FakeDB()
    _dog(db, "d1")
    _named(db)
    _counted_pick(db, "s1", "u-a", "d1", NOW)
    assert undo_pick(db, "u-a", "s1", now=NOW + MIN) is not None
    after = {k: dict(v) for k, v in db.docs.items()}
    assert undo_pick(db, "u-a", "s1", now=NOW + 2 * MIN) is None
    assert db.docs == after


@pytest.mark.parametrize(
    ("uid", "over", "after"),
    [
        ("u-b", {}, 5 * MIN),  # someone else's pick
        ("u-a", {}, 11 * MIN),  # too late
        ("u-a", {}, -MIN),  # from the future
        ("u-a", {"status": "approved"}, MIN),  # reviewed already
        ("u-a", {"answer": "none"}, MIN),
        ("u-a", {"pick": None}, MIN),
        ("u-a", {"createdAt": None}, MIN),
    ],
    ids=["theirs", "late", "future", "reviewed", "none", "no-pick", "no-time"],
)
def test_not_name_takes_back_nothing_it_may_not(uid: str, over: dict, after: dt.timedelta) -> None:
    db = FakeDB()
    _dog(db, "d1")
    _named(db)
    _counted_pick(db, "s1", "u-a", "d1", NOW)
    db.docs["scanConfirmations/s1"].update(over)
    before = {k: dict(v) for k, v in db.docs.items()}
    assert undo_pick(db, uid, "s1", now=NOW + after) is None
    assert db.docs == before
    assert undo_pick(db, "u-a", "missing", now=NOW + MIN) is None
