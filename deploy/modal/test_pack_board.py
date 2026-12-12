"""The pack board's points (ADR-0031): scoreboard.py writes them as they happen,
recount_scores.py recomputes them nightly, and erase_dog takes a deleted dog's
records with it. All on the in-memory Firestore from test_purge_deleted."""

from __future__ import annotations

import datetime as dt

import pytest
from dog_purge import erase_dog
from recount_scores import recount_scores
from scoreboard import (
    ADDS_PER_DAY,
    close_offer,
    find_offer,
    offer,
    picked,
    record_add,
    record_meet,
    board_name,
    is_generated_name,
    refresh_name,
    week_key,
)
from test_purge_deleted import AlreadyExists, FakeDB

# Saturday 21 Nov 2026, 12:00 in India.
NOW = dt.datetime(2026, 11, 21, 6, 30, tzinfo=dt.UTC)
MIN = dt.timedelta(minutes=1)


def _dog(db: FakeDB, dog_id: str, owner: str = "u-owner", status: str = "active") -> None:
    db.put(f"dogs/{dog_id}", name="Moti", status=status, registeredBy=owner)


def score(db: FakeDB, uid: str) -> dict:
    return db.docs[f"scores/{uid}"]


# --- weeks --------------------------------------------------------------------


def test_a_week_runs_monday_to_sunday_in_india() -> None:
    sunday_night_ist = dt.datetime(2026, 11, 22, 18, 29, tzinfo=dt.UTC)  # 23:59 IST
    monday_ist = dt.datetime(2026, 11, 22, 18, 31, tzinfo=dt.UTC)  # 00:01 IST Monday
    assert week_key(NOW) == week_key(sunday_night_ist) == "2026-W47"
    assert week_key(monday_ist) == "2026-W48"


# --- meets --------------------------------------------------------------------


def test_the_first_person_to_meet_a_dog_gets_15_and_the_owner_3() -> None:
    db = FakeDB()
    _dog(db, "d1")
    meet = record_meet(db, "u-a", "d1", "u-owner", now=NOW)
    assert meet is not None and meet.points == 15 and meet.first
    a = score(db, "u-a")
    assert (a["points"], a["met"], a["weekPoints"], a["weekMet"]) == (15, 1, 15, 1)
    assert "name" not in a and "showName" not in a  # no users doc: no row yet (R12)
    owner = score(db, "u-owner")
    assert (owner["points"], owner["met"], owner["weekPoints"]) == (3, 0, 3)
    assert db.docs["meets/u-a_d1"]["first"] is True


def test_the_second_person_gets_5_and_nobody_counts_twice() -> None:
    db = FakeDB()
    record_meet(db, "u-a", "d1", "u-owner", now=NOW)
    second = record_meet(db, "u-b", "d1", "u-owner", now=NOW)
    assert second is not None and second.points == 5 and not second.first
    assert record_meet(db, "u-b", "d1", "u-owner", now=NOW + MIN) is None
    assert score(db, "u-b")["points"] == 5
    assert score(db, "u-owner")["points"] == 6


def test_your_own_dog_is_never_a_meet() -> None:
    db = FakeDB()
    assert record_meet(db, "u-owner", "d1", "u-owner", now=NOW) is None
    assert db.docs == {}


def test_a_meet_is_created_never_overwritten() -> None:
    # A racing second request then fails its whole batch instead of counting twice.
    db = FakeDB()
    batches = []
    real = db.batch

    def spy():  # noqa: ANN202
        batches.append(real())
        return batches[-1]

    db.batch = spy  # type: ignore[method-assign]
    record_meet(db, "u-a", "d1", "u-owner", now=NOW)
    assert ("create", "meets/u-a_d1") in [(k, p) for b in batches for k, p, _ in b.ops]
    with pytest.raises(AlreadyExists):
        b = real()
        b.create(db.collection("meets").document("u-a_d1"), {"uid": "u-a"})
        b.set(db.collection("scores").document("u-a"), {"points": 99})
        b.commit()
    assert score(db, "u-a")["points"] == 15


def test_a_new_week_starts_this_weeks_numbers_from_zero() -> None:
    db = FakeDB()
    record_meet(db, "u-a", "d1", "u-owner", now=NOW)
    next_week = NOW + dt.timedelta(days=3)
    record_meet(db, "u-a", "d2", "u-owner", now=next_week)
    a = score(db, "u-a")
    assert (a["points"], a["met"]) == (30, 2)
    assert (a["weekKey"], a["weekPoints"], a["weekMet"]) == (week_key(next_week), 15, 1)


# --- adds ---------------------------------------------------------------------


def test_adding_a_dog_is_10_once() -> None:
    db = FakeDB()
    assert record_add(db, "u-owner", "d1", now=NOW) == 10
    assert record_add(db, "u-owner", "d1", now=NOW + MIN) is None  # its next photo
    s = score(db, "u-owner")
    assert (s["points"], s["added"], s["weekAdded"]) == (10, 1, 1)


def test_more_than_20_new_dogs_a_day_earn_nothing_but_tomorrow_does() -> None:
    db = FakeDB()
    for i in range(ADDS_PER_DAY):
        assert record_add(db, "u-owner", f"d{i}", now=NOW) == 10
    assert record_add(db, "u-owner", "extra", now=NOW) == 0
    assert db.docs["adds/extra"]["counted"] is False
    assert score(db, "u-owner")["added"] == ADDS_PER_DAY
    assert record_add(db, "u-owner", "tomorrow", now=NOW + dt.timedelta(days=1)) == 10


# --- "Could this be…?" --------------------------------------------------------


def test_an_offered_dog_can_be_confirmed_for_ten_minutes() -> None:
    db = FakeDB()
    offer(db, "u-a", ["d1", "d2"], now=NOW)
    assert find_offer(db, "u-a", "d2", now=NOW + 9 * MIN) is not None
    assert find_offer(db, "u-a", "d3", now=NOW + MIN) is None
    assert find_offer(db, "u-a", "d1", now=NOW + 11 * MIN) is None
    assert find_offer(db, "u-b", "d1", now=NOW + MIN) is None


def test_a_newer_scan_replaces_the_offer() -> None:
    db = FakeDB()
    offer(db, "u-a", ["d1"], now=NOW)
    offer(db, "u-a", ["d9"], now=NOW + MIN)
    assert find_offer(db, "u-a", "d1", now=NOW + 2 * MIN) is None


# --- picks (ADR-0038) ---------------------------------------------------------


def _pick(db: FakeDB, scan_id: str, uid: str, dog: str, **over: object) -> None:
    base = {
        "confirmerUid": uid,
        "dogId": dog,
        "answer": "yes",
        "status": "pending",
        "pick": {"shownCount": 3},
        "scan": {"score": 0.6},
    }
    db.docs[f"scanConfirmations/{scan_id}"] = base | over


def test_a_pick_scans_offer_names_no_dog_and_closes() -> None:
    db = FakeDB()
    offer(db, "u-a", [], "s1", now=NOW)
    assert db.docs["pendingMeets/u-a"] == {"dogIds": [], "at": NOW, "scanId": "s1"}
    found = find_offer(db, "u-a", "any", now=NOW + MIN)
    assert found is not None and found.scan_id == "s1"
    assert find_offer(db, "u-a", "any", now=NOW + 11 * MIN) is None
    close_offer(db, "u-a")
    assert find_offer(db, "u-a", "any", now=NOW + MIN) is None


def test_a_meet_needs_that_scans_own_stored_pick() -> None:
    db = FakeDB()
    assert not picked(db, "u-a", "d1", "s1", 0.97)  # nothing stored
    _pick(db, "s1", "u-a", "d1")
    assert picked(db, "u-a", "d1", "s1", 0.97)
    assert not picked(db, "u-a", "d2", "s1", 0.97)
    assert not picked(db, "u-b", "d1", "s1", 0.97)
    for broken in (
        {"answer": "none"},
        {"pick": None},
        {"scan": {"score": 0.97}},
        {"scan": {"score": None}},
    ):
        _pick(db, "s1", "u-a", "d1", **broken)
        assert not picked(db, "u-a", "d1", "s1", 0.97), broken


def test_a_rejected_pick_takes_its_meet_back_but_the_30_day_expiry_does_not() -> None:
    db = FakeDB()
    _dog(db, "d1")
    for uid in ("u-a", "u-owner"):
        db.put(f"users/{uid}", displayName=uid)
    record_meet(db, "u-a", "d1", "u-owner", scan_id="s1", now=NOW)
    assert db.docs["meets/u-a_d1"]["scanId"] == "s1"
    _pick(db, "s1", "u-a", "d1")
    for over, points in (
        ({}, 15),
        ({"status": "approved"}, 15),
        ({"status": "rejected", "reviewedBy": "auto"}, 15),
        ({"status": "rejected", "reviewedBy": "root"}, 0),
    ):
        _pick(db, "s1", "u-a", "d1", **over)
        recount_scores(db, now=NOW, dry_run=False)
        assert score(db, "u-a")["points"] == points, over
    del db.docs["scanConfirmations/s1"]
    recount_scores(db, now=NOW, dry_run=False)
    assert score(db, "u-a")["points"] == 0


def test_deleting_a_dog_takes_the_none_linked_to_it() -> None:
    db = FakeDB()
    db.docs["dogs/d1"] = {"registeredBy": "u-a", "status": "archived"}
    db.docs["scanConfirmations/n1"] = {"answer": "none", "confirmerUid": "u-a", "newDogId": "d1"}
    db.docs["scanConfirmations/n2"] = {"answer": "none", "confirmerUid": "u-a"}
    erase_dog(db, "d1")
    assert "scanConfirmations/n1" not in db.docs
    assert "scanConfirmations/n2" in db.docs


# --- names --------------------------------------------------------------------


def test_a_generated_name_or_stand_in_is_never_a_board_name() -> None:
    # R12: the rounds 1-7 pseudonyms ("Warm Buddy") and "Someone" never show.
    for fake in ("Happy Buddy", "Snug Visitor", "Lucky Companion", "Someone", " someone ", "a neighbour"):
        assert is_generated_name(fake.strip())
        assert board_name("u", {"displayName": fake}) is None
    for real in ("Asha", "derek randhawa", "Happy", "Buddy Holly", "Warm Buddy Jr"):
        assert not is_generated_name(real)
    assert board_name("u", {"displayName": "  derek   randhawa "}) == "derek randhawa"
    assert board_name("u", {"displayName": ""}) is None
    assert board_name("u", {"displayName": 7}) is None
    assert board_name("u", None) is None


def test_a_generated_name_comes_off_the_score() -> None:
    db = FakeDB()
    db.put("users/u-a", displayName="Warm Buddy")
    db.put("scores/u-a", points=5, name="Warm Buddy", weekKey=week_key(NOW))
    record_add(db, "u-a", "d9", now=NOW)
    assert "name" not in score(db, "u-a")
    db.docs["users/u-a"]["displayName"] = "Asha"
    refresh_name(db, "u-a", now=NOW)
    assert score(db, "u-a")["name"] == "Asha"


def test_the_name_follows_the_users_doc_and_a_rename() -> None:
    db = FakeDB()
    db.put("users/u-a", displayName="  Asha ")
    record_meet(db, "u-a", "d1", "u-owner", now=NOW)
    assert score(db, "u-a")["name"] == "Asha"
    assert "name" not in score(db, "u-owner")  # no users doc: scored, no row
    db.docs["users/u-a"]["displayName"] = "Asha R"
    refresh_name(db, "u-a", now=NOW)
    assert score(db, "u-a")["name"] == "Asha R"
    assert score(db, "u-a")["points"] == 15


@pytest.mark.parametrize("show", [False, None, "yes"])
def test_someone_who_had_hidden_their_name_is_marked_once(show: object) -> None:
    db = FakeDB()
    db.put("users/u-a", displayName="Asha")
    db.put("scores/u-a", points=5, showName=show, weekKey=week_key(NOW))
    record_add(db, "u-a", "d9", now=NOW)
    s = score(db, "u-a")
    assert "showName" not in s and s["hadHiddenName"] is True and s["name"] == "Asha"


def test_someone_who_showed_their_name_is_not_marked() -> None:
    db = FakeDB()
    db.put("scores/u-a", points=5, showName=True, name="Asha", weekKey=week_key(NOW))
    refresh_name(db, "u-a", now=NOW)
    assert "showName" not in score(db, "u-a") and "hadHiddenName" not in score(db, "u-a")


def test_deleting_a_dog_takes_its_meets_and_add_with_it() -> None:
    db = FakeDB()
    _dog(db, "d1")
    _dog(db, "d2")
    record_add(db, "u-owner", "d1", now=NOW)
    record_meet(db, "u-a", "d1", "u-owner", now=NOW)
    record_meet(db, "u-a", "d2", "u-owner", now=NOW)
    out = erase_dog(db, "d1", now=NOW)
    assert out.deleted["meets"] == 1 and out.deleted["adds"] == 1
    assert "meets/u-a_d1" not in db.docs and "adds/d1" not in db.docs
    assert "meets/u-a_d2" in db.docs


# --- the nightly recount ------------------------------------------------------


def _played(db: FakeDB) -> None:
    for uid in ("u-a", "u-b", "u-owner"):
        db.put(f"users/{uid}", displayName=uid.upper())
    for d in ("d1", "d2", "d3"):
        _dog(db, d)
    for d in ("d1", "d2", "d3"):
        record_add(db, "u-owner", d, now=NOW)
    record_meet(db, "u-a", "d1", "u-owner", now=NOW)
    record_meet(db, "u-a", "d2", "u-owner", now=NOW)
    record_meet(db, "u-b", "d1", "u-owner", now=NOW)


def test_a_recount_of_untouched_records_changes_nothing() -> None:
    db = FakeDB()
    _played(db)
    before = {k: v for k, v in db.docs.items() if k.startswith("scores/")}
    report = recount_scores(db, now=NOW, dry_run=False)
    assert report.changed == 0 and report.deleted == 0 and report.scores == 3
    assert {k: v for k, v in db.docs.items() if k.startswith("scores/")} == before


def test_an_archived_dogs_points_fall_away_and_come_back_on_restore() -> None:
    db = FakeDB()
    _played(db)
    db.docs["dogs/d1"]["status"] = "archived"
    recount_scores(db, now=NOW, dry_run=False)
    # u-a keeps d2 (15), u-b loses d1, the owner keeps d2 and d3 and one meet.
    assert score(db, "u-a")["points"] == 15
    assert (score(db, "u-b")["points"], score(db, "u-b")["met"]) == (0, 0)
    assert score(db, "u-owner")["points"] == 20 + 3
    db.docs["dogs/d1"]["status"] = "active"
    recount_scores(db, now=NOW, dry_run=False)
    assert score(db, "u-a")["points"] == 30
    assert score(db, "u-owner")["points"] == 30 + 9


def test_a_deleted_dog_falls_away_and_a_handed_over_dog_stops_counting_as_added() -> None:
    db = FakeDB()
    _played(db)
    erase_dog(db, "d2", now=NOW)
    # Account deletion leaves d3 with no registrant ("a neighbor").
    db.docs["dogs/d3"].pop("registeredBy")
    recount_scores(db, now=NOW, dry_run=False)
    assert score(db, "u-a")["points"] == 15
    owner = score(db, "u-owner")
    assert (owner["added"], owner["points"]) == (1, 10 + 6)


def test_last_weeks_records_count_all_time_but_not_this_week() -> None:
    db = FakeDB()
    _played(db)
    later = NOW + dt.timedelta(days=7)
    recount_scores(db, now=later, dry_run=False)
    a = score(db, "u-a")
    assert (a["points"], a["weekPoints"], a["weekKey"]) == (30, 0, week_key(later))


def test_the_recount_names_everyone_named_and_marks_the_hidden() -> None:
    db = FakeDB()
    _played(db)
    for uid in ("u-a", "u-b"):
        db.docs[f"scores/{uid}"].pop("name", None)
    db.docs["scores/u-a"]["showName"] = True
    db.docs["scores/u-b"]["showName"] = False
    db.docs["users/u-a"]["displayName"] = "Asha"
    recount_scores(db, now=NOW, dry_run=False)
    a, b = score(db, "u-a"), score(db, "u-b")
    assert a["name"] == "Asha" and "hadHiddenName" not in a and "showName" not in a
    assert b["name"] == "U-B" and b["hadHiddenName"] is True and "showName" not in b


def test_a_lost_increment_is_put_right() -> None:
    db = FakeDB()
    _played(db)
    db.docs["scores/u-a"]["points"] = 3
    report = recount_scores(db, now=NOW, dry_run=False)
    assert report.changed == 1
    assert score(db, "u-a")["points"] == 30


def test_a_deleted_account_with_nothing_left_loses_its_score() -> None:
    db = FakeDB()
    _played(db)
    db.docs.pop("users/u-b")
    db.docs.pop("meets/u-b_d1")  # account deletion removes its own meets
    report = recount_scores(db, now=NOW, dry_run=False)
    assert report.deleted == 1
    assert "scores/u-b" not in db.docs


def test_a_dry_run_writes_nothing() -> None:
    db = FakeDB()
    _played(db)
    db.docs["scores/u-a"]["points"] = 3
    report = recount_scores(db, now=NOW, dry_run=True)
    assert report.changed == 1
    assert score(db, "u-a")["points"] == 3
    assert "DRY RUN" in report.summary()
