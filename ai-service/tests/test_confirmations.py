"""Scan confirmations in the service (ADR-0036): the receipt a scan leaves, the
crop and breedAgreement the app gets, and how an approved "yes" becomes a
learned photo (hash check, dedupe, first writer wins, the per-dog cap, the kill
switch, delete). Torch-free: the fakes from the integration test, the in-memory
store, real FAISS."""

from __future__ import annotations

import base64
import datetime as dt
from io import BytesIO
from typing import Any

import numpy as np
import pytest
from PIL import Image

pytest.importorskip("faiss")

from app.admin.store import InMemoryAdminStore  # noqa: E402
from app.config import Settings  # noqa: E402
from app.pipeline.confirmations import (  # noqa: E402
    PLAIN_ANSWERS_CUTOFF,
    ConfirmationRecord,
    learned_key,
    learned_stamp,
    may_learn,
    pack_vector,
    scan_breed_agreement,
    sha256_hex,
)
from app.pipeline.ranking import BreedGuess, DogMeta  # noqa: E402
from app.pipeline.real import RealPipeline  # noqa: E402
from app.search.index import VectorIndex  # noqa: E402
from tests.test_pipeline_integration import (  # noqa: E402
    _DIM,
    GREEN,
    RED,
    FakeBreed,
    FakeDetector,
    FakeEmbedder,
    dog_jpeg,
)

ME = "me-uid"
PINK = (170, 20, 90)  # far enough from RED to be no duplicate, nearer RED than GREEN
MODEL = FakeEmbedder.model_id


def pipeline_with(
    *dogs: tuple[str, tuple[int, int, int]], **overrides: Any
) -> tuple[RealPipeline, InMemoryAdminStore]:
    store = InMemoryAdminStore()
    pipeline = RealPipeline(
        Settings(**overrides),
        FakeDetector(),
        FakeEmbedder(),
        FakeBreed(),
        VectorIndex(_DIM),
        store,
    )
    for i, (dog_id, tint) in enumerate(dogs):
        store.dog_registrant[dog_id] = "owner-uid"
        store.images[f"dogs/{dog_id}/photos/p{i}.jpg"] = dog_jpeg(tint, seed=i)
        assert pipeline.index_photo(dog_id, f"p{i}").indexed
    return pipeline, store


def approve(
    store: InMemoryAdminStore,
    conf_id: str,
    dog_id: str,
    crop: bytes,
    created_at: float = 1.0,
    *,
    receipt_sha: str | None = "match",
    plain: bool = False,
) -> ConfirmationRecord:
    """An approved yes in the store, as the listener would hand it over: a pick with
    the opt-in, or a [plain] answer from an older build."""
    store.confirmations[conf_id] = {
        "dogId": dog_id,
        "answer": "yes",
        "status": "approved",
        "crop": crop,
        "createdAt": created_at,
    }
    if not plain:
        store.confirmations[conf_id].update(pick={}, trainingOk=True)
    if receipt_sha is not None:
        sha = sha256_hex(crop) if receipt_sha == "match" else receipt_sha
        store.receipts[conf_id] = {"cropSha256": sha}
    return ConfirmationRecord(conf_id, dog_id, created_at, crop=crop)


def learn(pipeline: RealPipeline, *records: ConfirmationRecord) -> None:
    pipeline.apply_confirmation_changes(list(records))
    pipeline.wait_learning(timeout=30)


# --- the scan ------------------------------------------------------------------


def test_a_signed_in_scan_writes_a_receipt_of_exactly_what_it_returned() -> None:
    pipeline, store = pipeline_with(("red", RED), ("green", GREEN))
    result = pipeline.analyze(dog_jpeg(RED, seed=99), None, uid=ME)

    assert result.confirmation is not None
    scan_id = result.confirmation.scan_id
    assert len(scan_id) == 20
    receipt = store.receipts[scan_id]
    assert receipt["uid"] == ME
    assert receipt["pipelineVersion"] == result.pipeline_version
    assert receipt["breedTop3"] == [
        {"label": g.label, "confidence": g.confidence} for g in result.breed.top
    ]
    rows = receipt["rows"]
    assert list(rows) == [c.dog_id for c in result.match.candidates]
    for rank, candidate in enumerate(result.match.candidates):  # 0-based, as the app sends it
        assert rows[candidate.dog_id] == {
            "score": candidate.score,
            "rank": rank,
            "breedAgreement": candidate.breed_agreement,
        }
    jpeg = base64.b64decode(result.confirmation.crop)
    assert receipt["cropSha256"] == sha256_hex(jpeg)
    image = Image.open(BytesIO(jpeg))
    assert image.format == "JPEG" and max(image.size) <= 512
    assert len(jpeg) <= 140_000


def test_breed_agreement_is_in_the_response_for_two_purebred_sides() -> None:
    pipeline, _store = pipeline_with(("red", RED))
    pipeline.rebuild_index()  # the first photo's breed reaches the meta on a rebuild
    body = pipeline.analyze(dog_jpeg(RED, seed=99), None, uid=ME).model_dump(
        by_alias=True, exclude_none=True
    )
    assert body["match"]["candidates"][0]["breedAgreement"] == 1.0
    assert set(body["confirmation"]) == {"scanId", "crop"}


def test_no_uid_no_receipt_and_the_scan_is_unchanged() -> None:
    pipeline, store = pipeline_with(("red", RED))
    result = pipeline.analyze(dog_jpeg(RED, seed=99), None)
    assert result.confirmation is None
    assert store.receipts == {}
    assert result.match.candidates[0].dog_id == "red"


def test_no_candidates_no_receipt() -> None:
    pipeline, store = pipeline_with()
    result = pipeline.analyze(dog_jpeg(RED, seed=99), None, uid=ME)
    assert result.match.candidates == []
    assert result.confirmation is None and store.receipts == {}


def test_a_failed_receipt_write_never_fails_the_scan() -> None:
    pipeline, store = pipeline_with(("red", RED))

    def broken(*_args: Any, **_kwargs: Any) -> None:  # noqa: ANN401
        raise TimeoutError("firestore slow")

    store.write_scan_receipt = broken  # type: ignore[method-assign]
    result = pipeline.analyze(dog_jpeg(RED, seed=99), None, uid=ME)
    assert result.confirmation is None
    assert result.match.candidates[0].dog_id == "red"


@pytest.mark.parametrize(
    ("scan", "scan_open", "dog", "expected"),
    [
        ([BreedGuess("labrador", 0.9)], False, DogMeta([BreedGuess("labrador", 0.6)]), 0.6),
        ([], False, DogMeta([BreedGuess("labrador", 0.6)]), None),
        ([BreedGuess("labrador", 0.9)], True, DogMeta([BreedGuess("labrador", 0.6)]), None),
        ([BreedGuess("labrador", 0.9)], False, DogMeta(), None),
        ([BreedGuess("labrador", 0.9)], False, DogMeta(indie_or_mix=True), None),
        ([BreedGuess("labrador", 0.9)], False, None, None),
    ],
)
def test_breed_agreement_is_absent_when_either_side_is_open(
    scan: list[BreedGuess], scan_open: bool, dog: DogMeta | None, expected: float | None
) -> None:
    assert scan_breed_agreement(scan, scan_open, dog) == expected


# --- learning -------------------------------------------------------------------


def test_an_approved_yes_is_learned_and_matches_the_next_scan() -> None:
    pipeline, store = pipeline_with(("red", RED), ("green", GREEN))
    learn(pipeline, approve(store, "c1", "red", dog_jpeg(PINK, seed=7)))

    learned = store.confirmations["c1"]["learned"]
    assert learned["modelId"] == MODEL and len(learned["vector"]) == _DIM * 4
    assert learned_key("c1") in pipeline._vectors
    assert pipeline.index_size == 3
    top = pipeline.analyze(dog_jpeg(PINK, seed=8), None).match.candidates[0]
    assert top.dog_id == "red" and top.score > 0.99


def test_a_near_copy_of_a_photo_the_dog_has_is_skipped_as_duplicate() -> None:
    pipeline, store = pipeline_with(("red", RED))
    learn(pipeline, approve(store, "c1", "red", dog_jpeg(RED, seed=7)))
    assert store.confirmations["c1"]["learned"] == {"skipped": "duplicate", "modelId": MODEL}
    assert pipeline.index_size == 1


def test_a_crop_that_is_not_the_scans_is_skipped() -> None:
    pipeline, store = pipeline_with(("red", RED))
    learn(pipeline, approve(store, "c1", "red", dog_jpeg(PINK, seed=7), receipt_sha="0" * 64))
    assert store.confirmations["c1"]["learned"]["skipped"] == "crop_mismatch"


def test_an_expired_receipt_does_not_block_learning() -> None:
    pipeline, store = pipeline_with(("red", RED))
    learn(pipeline, approve(store, "c1", "red", dog_jpeg(PINK, seed=7), receipt_sha=None))
    assert "vector" in store.confirmations["c1"]["learned"]


def test_bytes_that_are_no_image_are_skipped() -> None:
    pipeline, store = pipeline_with(("red", RED))
    learn(pipeline, approve(store, "c1", "red", b"not a jpeg"))
    assert store.confirmations["c1"]["learned"]["skipped"] == "bad_image"


def test_the_first_writer_wins() -> None:
    pipeline, store = pipeline_with(("red", RED))
    record = approve(store, "c1", "red", dog_jpeg(PINK, seed=7))
    other = np.zeros(_DIM, dtype="float32")
    other[0] = 1.0
    store.confirmations["c1"]["learned"] = {"vector": pack_vector(other), "modelId": MODEL}
    # The listener saw it before the other instance's write landed.
    learn(pipeline, ConfirmationRecord("c1", "red", 1.0, crop=record.crop))
    stored = pipeline._vectors[learned_key("c1")][1]
    assert stored == pytest.approx(other.tolist())


def test_a_review_that_ends_before_the_write_learns_nothing() -> None:
    pipeline, store = pipeline_with(("red", RED))
    record = approve(store, "c1", "red", dog_jpeg(PINK, seed=7))
    store.confirmations["c1"]["status"] = "rejected"
    learn(pipeline, record)
    assert "learned" not in store.confirmations["c1"]
    assert learned_key("c1") not in pipeline._vectors


def test_a_deleted_confirmation_leaves_the_index() -> None:
    pipeline, store = pipeline_with(("red", RED))
    learn(pipeline, approve(store, "c1", "red", dog_jpeg(PINK, seed=7)))
    assert pipeline.index_size == 2
    learn(pipeline, ConfirmationRecord("c1", "red", 0.0, removed=True))
    assert learned_key("c1") not in pipeline._vectors
    assert pipeline.index_size == 1


def test_only_the_newest_learned_photos_count() -> None:
    pipeline, store = pipeline_with(("red", RED), learned_per_dog=2)
    tints = [(170, 20, 90), (170, 90, 20), (120, 20, 170)]
    for i, tint in enumerate(tints):
        learn(pipeline, approve(store, f"c{i}", "red", dog_jpeg(tint, seed=i), created_at=i))
    held = {k for k in pipeline._vectors if k.startswith("c:")}
    assert held == {learned_key("c1"), learned_key("c2")}
    assert pipeline.index_size == 3
    # Deleting a newer one brings the older one back.
    learn(pipeline, ConfirmationRecord("c2", "red", 0.0, removed=True))
    held = {k for k in pipeline._vectors if k.startswith("c:")}
    assert held == {learned_key("c0"), learned_key("c1")}


def test_a_rebuild_reads_learned_vectors_and_queues_the_rest() -> None:
    pipeline, store = pipeline_with(("red", RED))
    learn(pipeline, approve(store, "c1", "red", dog_jpeg(PINK, seed=7)))
    approve(store, "c2", "red", dog_jpeg((120, 20, 170), seed=3), created_at=2.0)

    fresh = RealPipeline(
        Settings(), FakeDetector(), FakeEmbedder(), FakeBreed(), VectorIndex(_DIM), store
    )
    fresh.rebuild_index()
    fresh.wait_learning(timeout=30)
    assert learned_key("c1") in fresh._vectors
    assert learned_key("c2") in fresh._vectors
    assert "vector" in store.confirmations["c2"]["learned"]
    assert fresh.index_size == 3


def test_a_skip_is_not_retried_by_a_rebuild() -> None:
    pipeline, store = pipeline_with(("red", RED))
    learn(pipeline, approve(store, "c1", "red", dog_jpeg(RED, seed=7)))
    assert store.confirmations["c1"]["learned"]["skipped"] == "duplicate"
    store.confirmations["c1"]["crop"] = dog_jpeg(PINK, seed=7)  # would now be learned
    pipeline.rebuild_index()
    pipeline.wait_learning(timeout=30)
    assert store.confirmations["c1"]["learned"]["skipped"] == "duplicate"


def test_an_archived_dog_keeps_its_learned_photos_out_of_search() -> None:
    pipeline, store = pipeline_with(("red", RED))
    store.dog_meta["red"] = DogMeta(active=False)
    pipeline.rebuild_index()
    learn(pipeline, approve(store, "c1", "red", dog_jpeg(PINK, seed=7)))
    assert learned_key("c1") in pipeline._vectors  # held for a restore
    assert pipeline.index_size == 0


def test_the_kill_switch_learns_nothing() -> None:
    pipeline, store = pipeline_with(("red", RED), learn_confirmations=False)
    learn(pipeline, approve(store, "c1", "red", dog_jpeg(PINK, seed=7)))
    assert "learned" not in store.confirmations["c1"]
    pipeline.rebuild_index()
    pipeline.wait_learning(timeout=30)
    assert "learned" not in store.confirmations["c1"]
    assert pipeline.index_size == 1


# --- the opt-in to teaching (ADR-0039) -----------------------------------------


@pytest.mark.parametrize(
    ("doc", "allowed"),
    [
        ({}, False),  # "Is this <dog>?" answers carry no pick (ADR-0040)
        ({"trainingOk": True}, True),
        ({"pick": {}}, False),
        ({"pick": {}, "trainingOk": False}, False),
        ({"pick": {}, "trainingOk": "true"}, False),
        ({"pick": {}, "trainingOk": 1}, False),
        ({"pick": {}, "trainingOk": True}, True),
    ],
)
def test_a_pick_teaches_only_with_its_opt_in(doc: dict[str, Any], allowed: bool) -> None:
    assert may_learn(doc) is allowed


def test_an_answer_without_the_opt_in_is_never_learned_or_read() -> None:
    crop = dog_jpeg(PINK, seed=7)
    cases: list[tuple[dict[str, Any], bool]] = [
        ({}, False),
        ({"pick": {}}, False),
        ({"pick": {}, "trainingOk": True}, True),
    ]
    for extra, learned in cases:
        pipeline, store = pipeline_with(("red", RED))
        record = approve(store, "c1", "red", crop, plain=True)
        store.confirmations["c1"].update(extra)
        learn(pipeline, record)  # even if the listener handed it over
        pipeline.rebuild_index()
        pipeline.wait_learning(timeout=30)
        assert ("learned" in store.confirmations["c1"]) is learned
        assert bool(list(store.iter_learned_confirmations())) is learned


def test_the_firestore_records_leave_out_a_pick_without_the_opt_in() -> None:
    from app.admin.firebase import _confirmation_change, _confirmation_record

    doc = {"dogId": "red", "pick": {}, "crop": b"x"}
    assert _confirmation_record("c1", doc, with_crop=True) is None
    kept = _confirmation_record("c1", {**doc, "trainingOk": True}, with_crop=True)
    assert kept is not None and kept.crop == b"x"

    class Change:
        class type:  # noqa: N801 — the SDK's attribute
            name = "ADDED"

        class document:  # noqa: N801
            id = "c1"

            @staticmethod
            def to_dict() -> dict[str, Any]:
                return doc

    change = _confirmation_change(Change)
    assert change.removed and change.crop is None


# --- plain answers and the cutoff (ADR-0040) -----------------------------------

BEFORE = PLAIN_ANSWERS_CUTOFF - dt.timedelta(seconds=1)
AFTER = PLAIN_ANSWERS_CUTOFF
_HELD: dict[str, Any] = {"vector": b"v", "modelId": MODEL}


@pytest.mark.parametrize(
    ("doc", "allowed"),
    [
        # Both the approval and the learning must be before the cutoff.
        ({"reviewedAt": BEFORE, "learned": {**_HELD, "addedAt": BEFORE}}, True),
        ({"reviewedAt": AFTER, "learned": {**_HELD, "addedAt": BEFORE}}, False),
        ({"reviewedAt": BEFORE, "learned": {**_HELD, "addedAt": AFTER}}, False),
        ({"reviewedAt": AFTER, "learned": {**_HELD, "addedAt": AFTER}}, False),
        # The owner's own yes was approved when it was created.
        ({"createdAt": BEFORE, "learned": {**_HELD, "addedAt": BEFORE}}, True),
        ({"createdAt": AFTER, "learned": _HELD}, False),
        # The review counts, not when it was sent.
        ({"createdAt": BEFORE, "reviewedAt": AFTER, "learned": _HELD}, False),
        # Approved before, but not in the gallery: never learned now.
        ({"reviewedAt": BEFORE}, False),
        ({"reviewedAt": BEFORE, "learned": None}, False),
        ({"reviewedAt": BEFORE, "learned": {"skipped": "duplicate", "modelId": MODEL}}, False),
        # An unknown time counts for nothing, unless it is already in the gallery.
        ({}, False),
        ({"learned": _HELD}, True),
        # Re-embedding found it a near copy under a new model, but it was in before.
        ({"reviewedAt": BEFORE, "learned": {"skipped": "duplicate", "addedAt": BEFORE}}, True),
        # A pick is never a plain answer.
        ({"pick": {}, "reviewedAt": BEFORE, "learned": {**_HELD, "addedAt": BEFORE}}, False),
        ({"trainingOk": True, "pick": {}, "reviewedAt": AFTER}, True),
        # Float seconds, as the in-memory store has them.
        ({"createdAt": BEFORE.timestamp(), "learned": _HELD}, True),
        ({"createdAt": AFTER.timestamp(), "learned": _HELD}, False),
    ],
)
def test_a_plain_answer_teaches_only_from_before_the_cutoff(
    doc: dict[str, Any], allowed: bool
) -> None:
    assert may_learn(doc) is allowed


def held_plain(
    store: InMemoryAdminStore, *, reviewed: dt.datetime, model: str = MODEL
) -> ConfirmationRecord:
    """A plain yes that is in the gallery already."""
    record = approve(store, "c1", "red", dog_jpeg(PINK, seed=7), plain=True)
    vector = np.zeros(_DIM, dtype="float32")
    vector[0] = 1.0
    learned = {"vector": pack_vector(vector), "modelId": model, "addedAt": BEFORE}
    store.confirmations["c1"].update(reviewedAt=reviewed, learned=learned)
    return record


def restarted(store: InMemoryAdminStore) -> RealPipeline:
    fresh = RealPipeline(
        Settings(), FakeDetector(), FakeEmbedder(), FakeBreed(), VectorIndex(_DIM), store
    )
    fresh.rebuild_index()
    fresh.wait_learning(timeout=30)
    return fresh


@pytest.mark.parametrize(("reviewed", "kept"), [(BEFORE, True), (AFTER, False)])
def test_a_held_plain_answer_across_a_rebuild_and_a_restart(
    reviewed: dt.datetime, kept: bool
) -> None:
    pipeline, store = pipeline_with(("red", RED))
    held_plain(store, reviewed=reviewed)
    before = dict(store.confirmations["c1"])
    pipeline.rebuild_index()
    pipeline.wait_learning(timeout=30)
    for one in (pipeline, restarted(store)):
        assert (learned_key("c1") in one._vectors) is kept
        assert one.index_size == (2 if kept else 1)
    assert store.confirmations["c1"] == before  # nothing stored is undone


def test_an_old_plain_answer_not_yet_learned_is_not_learned_by_a_restart() -> None:
    _, store = pipeline_with(("red", RED))
    approve(store, "c1", "red", dog_jpeg(PINK, seed=7), plain=True)
    store.confirmations["c1"]["reviewedAt"] = BEFORE
    fresh = restarted(store)
    assert fresh.index_size == 1
    assert "learned" not in store.confirmations["c1"]
    assert store.confirmations["c1"]["crop"]


def test_a_new_model_keeps_the_time_a_plain_answer_was_added() -> None:
    _, store = pipeline_with(("red", RED))
    held_plain(store, reviewed=BEFORE, model="an-older-model")
    fresh = restarted(store)
    learned = store.confirmations["c1"]["learned"]
    assert learned["modelId"] == MODEL and learned["addedAt"] == BEFORE
    assert learned_key("c1") in fresh._vectors
    assert learned_key("c1") in restarted(store)._vectors  # and stays


def test_the_time_written_beside_learned() -> None:
    now = "now"
    opted = {"trainingOk": True, "learned": {"addedAt": BEFORE}}
    plain = {"learned": {"vector": b"v", "addedAt": BEFORE}}
    assert learned_stamp(opted, {"vector": b"v"}, now) == {"addedAt": now}
    assert learned_stamp(opted, {"skipped": "duplicate"}, now) == {"at": now}
    assert learned_stamp(plain, {"vector": b"v"}, now) == {"addedAt": BEFORE}
    assert learned_stamp(plain, {"skipped": "duplicate"}, now) == {"addedAt": BEFORE}
    assert learned_stamp({"learned": {"vector": b"v"}}, {"vector": b"w"}, now) == {}


def test_the_firestore_records_keep_a_held_plain_answer_only() -> None:
    from app.admin.firebase import _confirmation_record

    doc = {"dogId": "red", "crop": b"x", "createdAt": BEFORE}
    assert _confirmation_record("c1", doc, with_crop=True) is None
    held = {**doc, "reviewedAt": BEFORE, "learned": {**_HELD, "addedAt": BEFORE}}
    assert _confirmation_record("c1", held, with_crop=False) is not None
    late = {**held, "reviewedAt": AFTER}
    assert _confirmation_record("c1", late, with_crop=False) is None
