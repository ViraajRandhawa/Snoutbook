"""The pack board in the routes (ADR-0031): which scans earn a meet, the
"Could this be…?" confirmation, the add on a first indexed photo, and the name
switch. The points arithmetic and the nightly recount are tested on an in-memory
Firestore in deploy/modal/test_pack_board.py."""

from __future__ import annotations

import time
from typing import Any

import pytest
from fastapi.testclient import TestClient

from app.admin.board import RecordingBoard
from app.api.meets import NEAR_COPY, get_board
from app.api.schemas import (
    AnalyzeResponse,
    Candidate,
    Detection,
    IndexResponse,
    Match,
    Quality,
)
from app.config import Settings, get_settings
from app.deps import get_pipeline
from app.main import create_app

ME = "me-uid"
OWNER = "owner-uid"
JPEG = b"\xff\xd8\xff\xe0fake"


class FakePipeline:
    def __init__(self, band: str = "high", score: float = 0.82, top: str = "d1") -> None:
        self.band, self.score, self.top = band, score, top
        self.owners = {"d1": OWNER, "d2": OWNER, "mine": ME}

    def analyze(  # noqa: ANN401
        self, data: bytes, geohash: str | None, client: Any, uid: str | None = None
    ) -> AnalyzeResponse:
        return AnalyzeResponse(
            detection=Detection(found=True),
            match=Match(
                band=self.band,
                candidates=[
                    Candidate(dogId=self.top, score=self.score),
                    Candidate(dogId="d2", score=self.score - 0.1),
                ],
            ),
            pipelineVersion="test",
        )

    def dog_registrant(self, dog_id: str) -> str | None:
        return self.owners.get(dog_id)

    def index_photo(self, dog_id: str, photo_id: str) -> IndexResponse:
        return IndexResponse(
            indexed=photo_id != "blurry",
            quality=Quality(dogConfidence=0.9, bboxArea=0.4, sharpness=0.8),
            breedWritten=True,
        )


class BrokenBoard(RecordingBoard):
    def record_meet(self, uid: str, dog_id: str, owner_uid: str | None) -> None:
        raise RuntimeError("firestore down")

    def record_add(self, uid: str, dog_id: str) -> None:
        raise RuntimeError("firestore down")


def client(pipeline: FakePipeline, board: RecordingBoard) -> TestClient:
    app = create_app()
    app.dependency_overrides[get_settings] = lambda: Settings(dev_uid=ME)
    app.dependency_overrides[get_pipeline] = lambda: pipeline
    app.dependency_overrides[get_board] = lambda: board
    return TestClient(app)


def scan(c: TestClient, **form: str) -> dict:
    response = c.post("/v1/analyze", files={"image": ("s.jpg", JPEG, "image/jpeg")}, data=form)
    assert response.status_code == 200
    return response.json()


# --- scans --------------------------------------------------------------------


def test_a_confident_camera_scan_of_someone_elses_dog_is_a_meet() -> None:
    board = RecordingBoard()
    body = scan(client(FakePipeline(), board), source="camera")
    assert body["meet"] == {"dogId": "d1", "points": 15, "first": True}
    assert board.meets == [(ME, "d1", OWNER)]


def test_an_old_app_without_source_counts_as_camera() -> None:
    board = RecordingBoard()
    body = scan(client(FakePipeline(), board))
    assert body["meet"]["points"] == 15


def test_a_gallery_photo_earns_nothing() -> None:
    board = RecordingBoard()
    body = scan(client(FakePipeline(), board), source="gallery")
    assert "meet" not in body
    assert board.meets == []
    assert body["match"]["band"] == "high"  # the scan itself is unchanged


def test_your_own_dog_earns_nothing() -> None:
    board = RecordingBoard()
    body = scan(client(FakePipeline(top="mine"), board), source="camera")
    assert "meet" not in body
    assert board.meets == []


@pytest.mark.parametrize("score", [NEAR_COPY, 0.999])
def test_a_near_copy_of_the_dogs_own_photo_earns_nothing(score: float) -> None:
    board = RecordingBoard()
    body = scan(client(FakePipeline(score=score), board), source="camera")
    assert "meet" not in body


def test_the_same_dog_twice_earns_once() -> None:
    board = RecordingBoard()
    c = client(FakePipeline(), board)
    assert scan(c, source="camera")["meet"]["points"] == 15
    assert "meet" not in scan(c, source="camera")


@pytest.mark.parametrize("pick", ["", "1", "2"])
def test_a_day_of_scans_has_an_end(pick: str) -> None:
    class FullDay(RecordingBoard):
        def scans_today(self, uid: str) -> int:
            assert uid == ME
            return Settings().scans_per_day

    c = client(FakePipeline(), FullDay())  # its pipeline would fail on a pick scan: never asked
    r = c.post("/v1/analyze", files={"image": ("s.jpg", JPEG, "image/jpeg")}, data={"pick": pick})
    assert r.status_code == 429 and r.json()["error"]["code"] == "RATE_LIMITED"
    assert "tomorrow" in r.json()["error"]["message"]


def test_the_last_scan_of_a_day_still_answers() -> None:
    class OneLeft(RecordingBoard):
        def scans_today(self, uid: str) -> int:
            return Settings().scans_per_day - 1

    assert scan(client(FakePipeline(), OneLeft()))["match"]["band"] == "high"


def test_a_limit_of_nothing_is_no_limit() -> None:
    c = client(FakePipeline(), RecordingBoard())
    c.app.dependency_overrides[get_settings] = lambda: Settings(dev_uid=ME, scans_per_day=0)
    assert scan(c)["match"]["band"] == "high"


@pytest.mark.parametrize("wait", [0.0, 0.5])
def test_a_count_that_fails_or_hangs_lets_the_scan_through(
    wait: float, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr("app.api.analyze.COUNT_SECONDS", 0.05)

    class Down(RecordingBoard):
        def scans_today(self, uid: str) -> int:
            time.sleep(wait)
            if not wait:
                raise RuntimeError("database down")
            return Settings().scans_per_day  # too late to matter

    assert scan(client(FakePipeline(), Down()))["match"]["band"] == "high"


def test_a_board_failure_never_fails_the_scan() -> None:
    body = scan(client(FakePipeline(), BrokenBoard()), source="camera")
    assert "meet" not in body
    assert body["match"]["candidates"][0]["dogId"] == "d1"


@pytest.mark.parametrize("band", ["mid", "low"])
def test_an_unconfirmed_scan_is_no_meet(band: str) -> None:
    board = RecordingBoard()
    body = scan(client(FakePipeline(band=band), board), source="camera")
    assert "meet" not in body
    assert board.meets == []


# --- "Could this be…?" --------------------------------------------------------


def test_yes_thats_them_on_an_offered_dog_is_a_meet() -> None:
    board = RecordingBoard()
    c = client(FakePipeline(band="mid"), board)
    scan(c, source="camera")
    assert board.offers[ME] == ["d1", "d2"]
    response = c.post("/v1/meets", json={"dogId": "d2"})
    assert response.status_code == 200
    assert response.json() == {"meet": {"dogId": "d2", "points": 15, "first": True}, "dog": None}


def test_a_dog_nobody_offered_is_no_meet() -> None:
    board = RecordingBoard()
    c = client(FakePipeline(band="mid"), board)
    scan(c, source="camera")
    assert c.post("/v1/meets", json={"dogId": "d9"}).json() == {"meet": None, "dog": None}
    assert board.meets == []


def test_a_gallery_could_this_be_offers_nothing() -> None:
    board = RecordingBoard()
    c = client(FakePipeline(band="mid"), board)
    scan(c, source="gallery")
    assert board.offers == {}
    assert c.post("/v1/meets", json={"dogId": "d1"}).json() == {"meet": None, "dog": None}


def test_confirming_your_own_dog_is_no_meet() -> None:
    board = RecordingBoard()
    board.offer(ME, ["mine"])
    c = client(FakePipeline(band="mid"), board)
    assert c.post("/v1/meets", json={"dogId": "mine"}).json() == {"meet": None, "dog": None}


def test_meets_need_sign_in() -> None:
    app = create_app()
    app.dependency_overrides[get_settings] = lambda: Settings(auth_enabled=True)
    c = TestClient(app)
    assert c.post("/v1/meets", json={"dogId": "d1"}).status_code == 401
    assert c.put("/v1/board/me", json={"showName": True}).status_code == 401
    assert c.post("/v1/meets/undo", json={"scanId": "s1"}).status_code == 401


# --- adds and names -----------------------------------------------------------


def test_a_dogs_first_checked_photo_counts_the_add_once() -> None:
    board = RecordingBoard()
    pipeline = FakePipeline()
    pipeline.owners["new"] = ME
    c = client(pipeline, board)
    body = {"storagePath": "ignored"}
    assert c.post("/v1/dogs/new/photos/blurry/index", json=body).status_code == 200
    assert board.adds == []  # a photo that didn't make it into search
    c.post("/v1/dogs/new/photos/p1/index", json=body)
    c.post("/v1/dogs/new/photos/p2/index", json=body)
    assert board.adds == [(ME, "new")]
    assert c.app.state.notifier.added == ["new"]  # "new dog nearby", once (ADR-0044)


def test_an_add_failure_never_fails_indexing() -> None:
    pipeline = FakePipeline()
    pipeline.owners["new"] = ME
    c = client(pipeline, BrokenBoard())
    response = c.post("/v1/dogs/new/photos/p1/index", json={"storagePath": "x"})
    assert response.status_code == 200
    assert response.json()["indexed"] is True
    assert c.app.state.notifier.added == []


def test_the_board_name_is_refreshed_and_never_hidden() -> None:
    board = RecordingBoard()
    c = client(FakePipeline(), board)
    for body in ({"showName": False}, {"showName": True}, {}, None):  # old builds, new app
        response = c.put("/v1/board/me", json=body)
        assert response.status_code == 200
        assert response.json() == {"showName": True}
    assert board.renamed == [ME] * 4


def test_stub_mode_serves_the_board_routes() -> None:
    c = TestClient(create_app())
    assert c.put("/v1/board/me", json={"showName": False}).status_code == 200
    assert c.post("/v1/meets", json={"dogId": "x"}).json() == {"meet": None, "dog": None}


class CappedBoard(RecordingBoard):
    """The pack board past the person's adds for the day: recorded, 0 points."""

    def record_add(self, uid: str, dog_id: str) -> int | None:
        super().record_add(uid, dog_id)
        return 0


def test_an_add_past_the_days_cap_announces_nothing() -> None:
    board = CappedBoard()
    pipeline = FakePipeline()
    pipeline.owners["new"] = ME
    c = client(pipeline, board)
    assert c.post("/v1/dogs/new/photos/p1/index", json={"storagePath": "x"}).status_code == 200
    assert board.adds == [(ME, "new")]
    assert c.app.state.notifier.added == []
