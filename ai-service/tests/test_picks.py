"""Picks (ADR-0038): which dogs a pick=1 scan returns for its area, what its
receipt records, and the route (no meet before the pick, one after it).
Torch-free: the fakes from the integration test, the in-memory store, real FAISS."""

from __future__ import annotations

import json
from types import SimpleNamespace
from typing import Any

import numpy as np
import pytest

pytest.importorskip("faiss")

from app.admin.board import RecordingBoard  # noqa: E402
from app.admin.firebase import _pins_callback, dog_meta_from_doc  # noqa: E402
from app.admin.store import InMemoryAdminStore  # noqa: E402
from app.api.schemas import AnalyzeResponse, Confirmation, TopGuess  # noqa: E402
from app.pipeline.geo import encode, neighbourhood  # noqa: E402
from app.pipeline.ranking import BreedGuess, DogMeta, area_dogs  # noqa: E402
from app.pipeline.real import RealPipeline, _best_cosine  # noqa: E402
from app.search.sync import DogChange, SyncStats  # noqa: E402
from tests.test_confirmations import ME, pipeline_with  # noqa: E402
from tests.test_index_sync import FakeWatch  # noqa: E402
from tests.test_pack_board_routes import FakePipeline, client, scan  # noqa: E402
from tests.test_pipeline_integration import GREEN, RED, FakeEmbedder, dog_jpeg  # noqa: E402

HERE = "tdr1y"
CELLS = neighbourhood(HERE) or []
NEXT = CELLS[1]
FAR = "u4pru"


def street(cell: str = HERE, **over: Any) -> DogMeta:
    return DogMeta(geohash=cell, kind="street", registrant="owner-uid", **over)


def pet(cell: str = HERE, registrant: str = "owner-uid") -> DogMeta:
    return DogMeta(geohash=cell, kind="pet", registrant=registrant)


def area_pipeline(metas: dict[str, DogMeta], **overrides: Any) -> RealPipeline:
    """RED dog d-red and GREEN dog d-green in search, plus the given metas."""
    overrides.setdefault("index_listen", False)
    pipeline, store = pipeline_with(("d-red", RED), ("d-green", GREEN), **overrides)
    pipeline.apply_dog_changes([DogChange(d, m) for d, m in metas.items()])
    return pipeline


def ids(result: AnalyzeResponse) -> list[str]:
    return [a.dog_id for a in result.match.area_scores or []]


def pick_scan(pipeline: RealPipeline, geohash: str | None = HERE, uid: str = ME) -> AnalyzeResponse:
    return pipeline.analyze(dog_jpeg(RED, seed=9), geohash, uid=uid, pick=True)


# --- cells ----------------------------------------------------------------------


def test_the_neighbourhood_is_the_cell_and_its_eight_neighbours() -> None:
    assert CELLS[0] == HERE
    assert len(set(CELLS)) == 9
    assert all(len(c) == 5 for c in CELLS)
    # Symmetric: every neighbour has this cell as a neighbour too.
    assert all(HERE in (neighbourhood(c) or []) for c in CELLS)


def test_the_neighbourhood_wraps_the_date_line_and_survives_a_pole() -> None:
    fiji = neighbourhood(encode(-17.0, 179.99, 5)) or []
    assert len(fiji) == 9
    assert encode(-17.0, -179.99, 5) in fiji
    assert len(neighbourhood(encode(89.99, 10.0, 5)) or []) == 6


@pytest.mark.parametrize("bad", [None, "", "tdr1", "tdr1!", "aaaaa"])
def test_a_missing_coarse_or_malformed_cell_has_no_neighbourhood(bad: str | None) -> None:
    assert neighbourhood(bad) is None


def test_a_longer_geohash_is_cut_to_five() -> None:
    assert neighbourhood("tdr1yxyz") == CELLS


# --- area_dogs --------------------------------------------------------------------


def area(metas: dict[str, DogMeta], **over: Any) -> tuple[list[str], bool]:
    args: dict[str, Any] = {"uid": ME, "pinned_pets": set(), "cap": 200, "salt": "s1", **over}
    return area_dogs(metas, CELLS, **args)


def test_only_active_dogs_with_a_place_in_the_nine_cells() -> None:
    found, cut = area(
        {
            "own": street(),
            "next": street(NEXT + "abc"),
            "far": street(FAR),
            "archived": street(active=False),
            "nowhere": DogMeta(kind="street", registrant="owner-uid"),
        }
    )
    assert set(found) == {"own", "next"} and not cut


def test_a_dog_without_a_registrant_is_left_out() -> None:
    assert area({"ownerless": DogMeta(geohash=HERE, kind="street")})[0] == []
    assert area({"ownerless": DogMeta(geohash=HERE, kind="street")}, uid=None)[0] == []


def test_a_pet_shows_with_its_pin_on_or_to_its_registrant() -> None:
    metas = {"pin-on": pet(), "pin-off": pet(), "mine": pet(registrant=ME)}
    assert set(area(metas, pinned_pets={"pin-on"})[0]) == {"pin-on", "mine"}


def test_unknown_pins_leave_other_peoples_pets_out() -> None:
    metas = {"pet": pet(), "mine": pet(registrant=ME), "street": street()}
    assert set(area(metas, pinned_pets=None)[0]) == {"mine", "street"}


def test_a_dog_of_no_kind_is_treated_as_a_pet() -> None:
    assert area({"old": DogMeta(geohash=HERE, registrant="owner-uid")})[0] == []


def test_the_cap_keeps_the_own_cell_and_cuts_the_rest_at_random() -> None:
    metas = {f"own{i}": street() for i in range(3)} | {f"n{i}": street(NEXT) for i in range(40)}
    first, cut = area(metas, cap=10)
    assert cut and len(first) == 10
    assert {"own0", "own1", "own2"} <= set(first)
    assert area(metas, cap=10, salt="s1")[0] == first  # stable within a scan
    assert area(metas, cap=10, salt="s2")[0] != first
    assert not area(metas, cap=43)[1]


def test_kind_and_registrant_come_from_the_dog_document() -> None:
    meta = dog_meta_from_doc({"kind": "pet", "registeredBy": "u1", "status": "active"})
    assert (meta.kind, meta.registrant) == ("pet", "u1")
    odd = dog_meta_from_doc({"kind": 3, "registeredBy": ""})
    assert (odd.kind, odd.registrant) == (None, None)


# --- the scan -----------------------------------------------------------------------


def test_the_best_cosine_is_the_best_photos() -> None:
    query = np.array([1.0, 0.0], dtype=np.float32)
    assert _best_cosine(query, [[0.6, 0.8], [0.8, 0.6]]) == pytest.approx(0.8)
    assert _best_cosine(query, []) is None
    assert _best_cosine(query, None) is None


def test_area_scores_have_no_floor_and_no_breed_gate() -> None:
    other_breed = street(breed_top=[BreedGuess(label="pug", confidence=0.99)])
    pipeline = area_pipeline(
        {"d-red": street(), "d-green": other_breed, "no-photo": street(), "far": street(FAR)}
    )
    result = pick_scan(pipeline)
    assert ids(result) == ["d-green", "d-red", "no-photo"]
    by_id = {a.dog_id: a for a in result.match.area_scores or []}
    assert by_id["no-photo"].score is None
    red, green = by_id["d-red"].score, by_id["d-green"].score
    assert red is not None and green is not None and red > green
    assert result.model_id == FakeEmbedder.model_id
    assert result.match.area_truncated is None
    body = json.loads(result.model_dump_json(by_alias=True, exclude_none=True))
    assert {"dogId": "no-photo"} in [
        {k: v for k, v in a.items() if k == "dogId"} for a in body["match"]["areaScores"]
    ]
    assert all("score" not in a for a in body["match"]["areaScores"] if a["dogId"] == "no-photo")


def test_no_geohash_no_area_and_a_cell_without_dogs_an_empty_one() -> None:
    pipeline = area_pipeline({"d-red": street(FAR)})
    assert pick_scan(pipeline, None).match.area_scores is None
    assert pick_scan(pipeline, HERE).match.area_scores == []


def test_a_scan_without_pick_is_unchanged() -> None:
    pipeline = area_pipeline({"d-red": street()})
    result = pipeline.analyze(dog_jpeg(RED, seed=9), HERE, uid=ME)
    assert result.match.area_scores is None
    assert result.match.top is None
    assert result.model_id is None
    receipt = next(iter(pipeline._store.receipts.values()))
    assert not {"area", "topDogId", "topScore", "modelId"} & set(receipt)


def test_top_is_the_first_candidate_else_the_best_of_the_area() -> None:
    pipeline = area_pipeline({"d-red": street(), "d-green": street()})
    result = pick_scan(pipeline)
    first = result.match.candidates[0]
    assert result.match.top == TopGuess(dogId=first.dog_id, score=first.score)

    bare = area_pipeline({"d-red": street(), "d-green": street()}, show_floor=1.01)
    result = pick_scan(bare)
    assert result.match.candidates == []
    best = max(result.match.area_scores or [], key=lambda a: a.score or 0.0)
    assert best.score is not None
    assert result.match.top == TopGuess(dogId=best.dog_id, score=best.score)


def test_the_receipt_holds_exactly_what_was_returned() -> None:
    pipeline = area_pipeline({"d-red": street(), "no-photo": street()})
    result = pick_scan(pipeline)
    assert result.confirmation is not None
    receipt = pipeline._store.receipts[result.confirmation.scan_id]
    assert receipt["area"] == {
        a.dog_id: {"score": a.score, "breedAgreement": a.breed_agreement}
        for a in result.match.area_scores or []
    }
    assert set(receipt["rows"]) == {c.dog_id for c in result.match.candidates}
    assert result.match.top is not None
    assert (receipt["topDogId"], receipt["topScore"]) == (
        result.match.top.dog_id,
        result.match.top.score,
    )
    assert receipt["modelId"] == FakeEmbedder.model_id


def test_an_area_dog_alone_is_enough_for_a_confirmation() -> None:
    pipeline, _ = pipeline_with(index_listen=False)
    pipeline.apply_dog_changes([DogChange("no-photo", street())])
    result = pick_scan(pipeline)
    assert result.match.candidates == []
    assert result.match.top is None
    assert result.confirmation is not None
    receipt = pipeline._store.receipts[result.confirmation.scan_id]
    assert (receipt["topDogId"], receipt["topScore"]) == (None, None)
    assert pick_scan(pipeline, FAR).confirmation is None  # nobody to pick
    assert pick_scan(pipeline, None).confirmation is None


def test_the_cap_holds_and_the_receipt_stays_small() -> None:
    metas = {f"dog-{i:016d}": street(NEXT) for i in range(260)} | {"d-red": street()}
    result = pick_scan(area_pipeline(metas))
    assert len(ids(result)) == 200
    assert "d-red" in ids(result)
    assert result.match.area_truncated is True
    assert ids(result) == sorted(ids(result))  # the order says nothing
    # Every score as long as a double gets; far below Firestore's 1 MiB document.
    area_json = json.dumps(
        {d: {"score": 0.1234567890123456, "breedAgreement": 0.25} for d in ids(result)}
    )
    assert len(area_json) < 30_000


# --- pins -----------------------------------------------------------------------


class PinWatchStore(InMemoryAdminStore):
    def watch_index(self, model_id: str, *, on_pinned_pets: Any, **kw: Any) -> FakeWatch:
        self.on_pinned_pets = on_pinned_pets
        self.watch = FakeWatch()
        return self.watch


def listening_pipeline() -> tuple[RealPipeline, PinWatchStore]:
    pipeline = area_pipeline({"pet": pet(), "mine": pet(registrant=ME)}, index_listen=True)
    store = PinWatchStore()
    store.receipts = pipeline._store.receipts
    pipeline._store = store
    return pipeline, store


def test_a_pin_turned_off_takes_the_pet_out_at_once() -> None:
    pipeline, store = listening_pipeline()
    assert pipeline.start_listening()
    store.on_pinned_pets({"pet"})
    assert ids(pick_scan(pipeline)) == ["mine", "pet"]
    store.on_pinned_pets(set())
    assert ids(pick_scan(pipeline)) == ["mine"]


def test_pins_not_loaded_yet_or_a_dead_listener_leave_other_peoples_pets_out() -> None:
    pipeline, store = listening_pipeline()
    assert ids(pick_scan(pipeline)) == ["mine"]  # no listener
    assert pipeline.start_listening()
    assert ids(pick_scan(pipeline)) == ["mine"]  # no snapshot yet
    store.on_pinned_pets({"pet"})
    assert ids(pick_scan(pipeline)) == ["mine", "pet"]
    store.watch.close()
    assert pipeline._pets_on_map() is None
    with pytest.MonkeyPatch.context() as patch:  # no reopening while we look
        patch.setattr(pipeline, "start_listening", lambda: False)
        assert ids(pick_scan(pipeline)) == ["mine"]


def test_without_listeners_the_pins_come_with_each_rebuild() -> None:
    pipeline = area_pipeline({"pet": pet()})
    assert ids(pick_scan(pipeline)) == []  # never read
    pipeline._store.pinned_pets = {"pet"}
    pipeline._pinned_pets = pipeline._read_pinned_pets()
    assert ids(pick_scan(pipeline)) == ["pet"]

    def boom() -> Any:
        raise RuntimeError("firestore down")

    pipeline._store.iter_pinned_pets = boom
    pipeline._pinned_pets = pipeline._read_pinned_pets()
    assert ids(pick_scan(pipeline)) == []


def test_the_pin_listener_hands_over_the_whole_set_and_survives_errors() -> None:
    seen: list[set[str]] = []
    stats = SyncStats()
    callback = _pins_callback(seen.append, stats)
    callback([], [], None)  # an empty first snapshot still says "loaded"
    callback([SimpleNamespace(id="a"), SimpleNamespace(id="b")], [1, 2], None)
    callback([SimpleNamespace(id="b")], [1], None)
    assert seen == [set(), {"a", "b"}, {"b"}]

    def boom(_: set[str]) -> None:
        raise RuntimeError

    _pins_callback(boom, None)([], [], None)


# --- the route --------------------------------------------------------------------


class PickPipeline(FakePipeline):
    picks: list[bool]

    def analyze(self, *args: Any, pick: bool = False, **kw: Any) -> AnalyzeResponse:
        self.picks = [*getattr(self, "picks", []), pick]
        result = super().analyze(*args, **kw)
        if pick:
            result.confirmation = Confirmation(scanId="s1", crop="")
        return result


def meet(c: Any, dog_id: str) -> Any:
    return c.post("/v1/meets", json={"dogId": dog_id}).json().get("meet")


def test_a_pick_scan_earns_no_meet_and_offers_its_scan_only() -> None:
    board, pipeline = RecordingBoard(), PickPipeline()
    body = scan(client(pipeline, board), source="camera", pick="1")
    assert "meet" not in body
    assert board.meets == []
    assert pipeline.picks == [True]
    assert board.offers == {ME: []} and board.offer_scans == {ME: "s1"}


@pytest.mark.parametrize("pick", [{}, {"pick": "0"}, {"pick": "true"}])
def test_any_other_pick_value_is_an_ordinary_scan(pick: dict[str, str]) -> None:
    board, pipeline = RecordingBoard(), PickPipeline()
    assert scan(client(pipeline, board), **pick)["meet"]["points"] == 15
    assert pipeline.picks == [False]


def test_a_gallery_pick_scan_offers_nothing() -> None:
    board = RecordingBoard()
    scan(client(PickPipeline(), board), source="gallery", pick="1")
    assert board.offers == {}


def test_a_meet_follows_a_stored_pick_once_per_scan() -> None:
    board = RecordingBoard()
    c = client(PickPipeline(), board)
    scan(c, source="camera", pick="1")
    assert meet(c, "d1") is None  # nothing stored yet
    board.picks["s1"] = (ME, "d1", 0.82)
    assert meet(c, "d2") is None  # not the dog that was picked
    assert meet(c, "d1")["points"] == 15
    board.picks["s1"] = (ME, "d2", 0.82)
    assert meet(c, "d2") is None  # this scan has earned its meet


@pytest.mark.parametrize(
    "stored",
    [("someone-else", "d1", 0.8), (ME, "d1", 0.97), (ME, "d1", None)],
)
def test_someone_elses_pick_a_near_copy_or_an_unscored_dog_earns_nothing(
    stored: tuple[str, str, float | None],
) -> None:
    board = RecordingBoard()
    c = client(PickPipeline(), board)
    scan(c, pick="1")
    board.picks["s1"] = stored
    assert meet(c, "d1") is None


def test_your_own_picked_dog_earns_nothing() -> None:
    board = RecordingBoard()
    c = client(PickPipeline(), board)
    scan(c, pick="1")
    board.picks["s1"] = (ME, "mine", 0.8)
    assert meet(c, "mine") is None
