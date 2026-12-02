"""Area picks (ADR-0044): a pick=2 scan checks and crops the dog, then lists its
area's dogs unscored on the receipt. Nothing is embedded, classified or searched.
Torch-free: the same fakes as test_picks."""

from __future__ import annotations

from typing import Any

import pytest

pytest.importorskip("faiss")

from app.admin.board import RecordingBoard  # noqa: E402
from app.api.schemas import AnalyzeResponse, Confirmation, Detection  # noqa: E402
from app.errors import NoDogDetected  # noqa: E402
from app.pipeline.real import RealPipeline  # noqa: E402
from tests.test_confirmations import ME  # noqa: E402
from tests.test_pack_board_routes import client, scan  # noqa: E402
from tests.test_picks import FAR, HERE, NEXT, PickPipeline, area_pipeline, pet, street  # noqa: E402
from tests.test_pipeline_integration import RED, dog_jpeg  # noqa: E402


def area_scan(
    pipeline: RealPipeline, geohash: str | None = HERE, uid: str | None = ME
) -> AnalyzeResponse:
    return pipeline.analyze_area(dog_jpeg(RED, seed=9), geohash, uid=uid)


def receipt(pipeline: RealPipeline, result: AnalyzeResponse) -> dict[str, Any]:
    assert result.confirmation is not None
    return pipeline._store.receipts[result.confirmation.scan_id]  # type: ignore[attr-defined]


def test_an_area_scan_ranks_nothing_and_says_nothing_about_the_dog() -> None:
    pipeline = area_pipeline({"s-here": street(), "s-next": street(NEXT), "s-far": street(FAR)})
    calls = {"embed": 0, "breed": 0}
    real_embed, real_breed = pipeline._embedder.embed, pipeline._breed.raw_probs  # type: ignore[attr-defined]

    def embed(*a: Any, **k: Any) -> Any:
        calls["embed"] += 1
        return real_embed(*a, **k)

    def raw_probs(*a: Any, **k: Any) -> Any:
        calls["breed"] += 1
        return real_breed(*a, **k)

    pipeline._embedder.embed = embed  # type: ignore[attr-defined,method-assign]
    pipeline._breed.raw_probs = raw_probs  # type: ignore[attr-defined,method-assign]
    result = area_scan(pipeline)
    assert calls == {"embed": 0, "breed": 0}
    assert result.match is None and result.breed is None and result.model_id is None
    body = result.model_dump(by_alias=True, exclude_none=True)
    assert set(body) == {"detection", "pipelineVersion", "confirmation"}


def test_its_receipt_lists_the_area_unscored_with_round_6_keys() -> None:
    pipeline = area_pipeline({"s-here": street(), "s-next": street(NEXT), "s-far": street(FAR)})
    r = receipt(pipeline, area_scan(pipeline))
    assert r["mode"] == "area" and r["uid"] == ME
    assert r["rows"] == {}
    # d-red and d-green (pipeline_with) carry no meta: they aren't in any area.
    assert r["area"] == {
        "s-here": {"score": None, "breedAgreement": None},
        "s-next": {"score": None, "breedAgreement": None},
    }
    assert r["topDogId"] is None and r["topScore"] is None and r["modelId"] is None
    assert r["breedTop3"] == []
    assert len(r["cropSha256"]) == 64 and r["pipelineVersion"]


def test_pets_count_only_pinned_or_your_own() -> None:
    pipeline = area_pipeline({"p-theirs": pet(), "p-mine": pet(registrant=ME)})
    assert set(receipt(pipeline, area_scan(pipeline))["area"]) == {"p-mine"}


def test_the_area_is_not_cut_at_200() -> None:
    metas = {f"s{i:04d}": street() for i in range(450)}
    pipeline = area_pipeline(metas)
    assert len(receipt(pipeline, area_scan(pipeline))["area"]) == 450


def test_a_scan_without_a_place_still_gets_a_receipt_for_your_own_or_met_dog() -> None:
    pipeline = area_pipeline({"s-here": street()})
    r = receipt(pipeline, area_scan(pipeline, geohash=None))
    assert r["area"] == {} and r["mode"] == "area"


def test_no_receipt_without_a_signed_in_person() -> None:
    pipeline = area_pipeline({"s-here": street()})
    assert area_scan(pipeline, uid=None).confirmation is None


def test_no_dog_in_the_photo_is_the_same_422_as_any_scan() -> None:
    pipeline = area_pipeline({"s-here": street()})
    pipeline._detector.detect = lambda image: []  # type: ignore[attr-defined,method-assign]
    with pytest.raises(NoDogDetected):
        area_scan(pipeline)


# --- route ----------------------------------------------------------------------


class AreaPipeline(PickPipeline):
    areas: int = 0

    def analyze_area(self, *args: Any, **kw: Any) -> AnalyzeResponse:
        self.areas += 1
        return AnalyzeResponse(
            detection=Detection(found=True),
            pipelineVersion="test",
            confirmation=Confirmation(scanId="a1", crop=""),
        )


def test_pick_2_goes_to_the_area_scan_and_offers_its_receipt() -> None:
    board, pipeline = RecordingBoard(), AreaPipeline()
    body = scan(client(pipeline, board), source="camera", pick="2")
    assert pipeline.areas == 1 and getattr(pipeline, "picks", []) == []
    assert "match" not in body and "meet" not in body
    assert body["confirmation"]["scanId"] == "a1"
    assert board.offers == {ME: []} and board.offer_scans == {ME: "a1"}


def test_a_gallery_area_scan_offers_nothing() -> None:
    board = RecordingBoard()
    scan(client(AreaPipeline(), board), source="gallery", pick="2")
    assert board.offers == {}
