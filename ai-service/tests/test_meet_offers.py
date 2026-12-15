"""Duet M12: one offer per scan, and POST /v1/meets may name the scan it answers.

pending_meets keeps the 3 newest offers per person (sb37's migration
20261211101400_meet_offers.sql); RecordingBoard keeps the same rows.
"""

from __future__ import annotations

from typing import Any

from app.admin.board import RecordingBoard
from tests.test_confirmations import ME
from tests.test_pack_board_routes import FakePipeline, client, scan


def meet(c: Any, dog_id: str, scan_id: str | None = None) -> Any:
    body = {"dogId": dog_id} | ({"scanId": scan_id} if scan_id else {})
    r = c.post("/v1/meets", json=body)
    assert r.status_code == 200
    return r.json()["meet"]


def two_pick_scans() -> tuple[Any, RecordingBoard]:
    board = RecordingBoard()
    board.offer(ME, [], "s1")
    board.picks["s1"] = (ME, "d1", 0.82)
    board.offer(ME, [], "s2")  # a second scan before the first one's "yes" landed
    return client(FakePipeline(), board), board


def test_a_second_scan_keeps_the_first_ones_points() -> None:
    c, board = two_pick_scans()
    assert meet(c, "d1", "s1")["points"] == 15
    assert board.offer_rows[ME] == [("s2", [])]  # s1 used up, s2 still open


def test_an_old_build_without_scan_id_answers_the_newest_scan_as_before() -> None:
    c, _ = two_pick_scans()
    assert meet(c, "d1") is None  # s2 has no stored pick of d1


def test_a_late_answer_does_not_land_on_another_scan() -> None:
    c, board = two_pick_scans()
    board.picks["s2"] = (ME, "d2", 0.8)
    assert meet(c, "d2", "s1") is None  # d2 was picked on s2, not s1
    assert meet(c, "d2", "s2")["dogId"] == "d2"


def test_a_scan_with_no_offer_of_its_own_is_no_meet() -> None:
    c, _ = two_pick_scans()
    assert meet(c, "d1", "s9") is None


def test_a_camera_could_this_be_still_counts_when_the_app_names_its_scan() -> None:
    # Camera ("mid") offers are kept without a scan id, as before.
    board = RecordingBoard()
    c = client(FakePipeline(band="mid"), board)
    scan(c, source="camera")
    assert meet(c, "d2", "any-scan-id")["points"] == 15


def test_only_the_three_newest_offers_are_kept() -> None:
    board = RecordingBoard()
    for s in ("s1", "s2", "s3", "s4"):
        board.offer(ME, [], s)
    assert [r[0] for r in board.offer_rows[ME]] == ["s2", "s3", "s4"]
    assert board.find_offer(ME, "d1", "s1") is None


def test_a_bad_scan_id_is_a_400_not_a_meet() -> None:
    c = client(FakePipeline(), RecordingBoard())
    assert c.post("/v1/meets", json={"dogId": "d1", "scanId": ""}).status_code in (400, 422)


def test_a_camera_offer_older_than_a_pick_offer_still_counts() -> None:
    # sb15's #157 review (S2): camera scan A, then pick scan B within ten minutes,
    # then the yes for A naming A. The newest offer is B's, which used to hide A's.
    board = RecordingBoard()
    c = client(FakePipeline(band="mid"), board)
    scan(c, source="camera")
    board.offer(ME, [], "scan-b")
    assert meet(c, "d2", "scan-a")["points"] == 15
    assert [r[0] for r in board.offer_rows[ME]] == [None, "scan-b"]  # B is still open


def test_a_camera_meet_leaves_a_pending_pick_offer_open() -> None:
    # sb15's LOW on #157: a camera meet returns before any close_offer, so a pick
    # scan's offer survives it and its own yes still counts.
    board = RecordingBoard()
    c = client(FakePipeline(band="mid"), board)
    scan(c, source="camera")
    board.offer(ME, [], "scan-b")
    board.picks["scan-b"] = (ME, "d1", 0.82)
    assert meet(c, "d2", "scan-a") is not None
    assert meet(c, "d1", "scan-b") is not None


def test_the_camera_offer_lookup_ignores_pick_offers() -> None:
    from app.admin.board import CAMERA_OFFER

    board = RecordingBoard()
    board.offer(ME, [], "s1")
    assert board.find_offer(ME, "d1", CAMERA_OFFER) is None
    board.offer(ME, ["d1"])
    board.offer(ME, [], "s2")
    found = board.find_offer(ME, "d1", CAMERA_OFFER)
    assert found is not None and found.scan_id is None
    assert board.find_offer(ME, "d9", CAMERA_OFFER) is None  # not a dog it offered
