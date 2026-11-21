"""Round 5b match quality (ADR-0035): the breed gate, the show floor, one row
per dog, and a hand-archived dog out of search.

The numbers are the ones measured on dev2 on 2026-11-21: a Labrador scan
(Simba) against three beagle registrations (Fofo, two of them the same photos),
with cosines up to 0.64 for the beagles against 0.56-0.77 for Simba's own photos.
"""

from __future__ import annotations

import pytest

from app.api.schemas import Candidate
from app.config import Settings
from app.pipeline.ranking import (
    BreedGuess,
    DogMeta,
    breed_gate,
    breed_overlap,
    build_match,
    collapse_duplicates,
)

SETTINGS = Settings()

LAB_SCAN = [
    BreedGuess("labrador-retriever", 0.86),
    BreedGuess("golden-retriever", 0.05),
    BreedGuess("beagle", 0.03),
]
# Fofo's stored breed: the mean over 7 photos, beagle top-1 with a Labrador tail.
FOFO = DogMeta(breed_top=[BreedGuess("beagle", 0.78), BreedGuess("labrador-retriever", 0.12)])
SIMBA = DogMeta(breed_top=[BreedGuess("labrador-retriever", 0.84), BreedGuess("indie", 0.08)])
SIMBA_OWNER = DogMeta(breed_top=[BreedGuess("labrador-retriever", 1.0)])  # breedLabel set
INDIE_DOG = DogMeta(breed_top=[BreedGuess("indie", 0.71)], indie_or_mix=True)


def _c(dog_id: str, score: float) -> Candidate:
    return Candidate(dogId=dog_id, score=score)


def _gate(candidates, meta, scan=LAB_SCAN, scan_indie=False, settings=SETTINGS):  # type: ignore[no-untyped-def]
    return breed_gate(
        candidates, settings, scan_breed=scan, scan_indie_or_mix=scan_indie, dog_meta=meta
    )


# --- the overlap ----------------------------------------------------------------


def test_overlap_is_the_shared_probability_mass() -> None:
    assert breed_overlap(LAB_SCAN, FOFO.breed_top) == pytest.approx(0.12 + 0.03)
    assert breed_overlap(LAB_SCAN, SIMBA_OWNER.breed_top) == pytest.approx(0.86)
    assert breed_overlap([], FOFO.breed_top) == 0.0


# --- the gate -------------------------------------------------------------------


def test_a_labrador_scan_drops_the_beagles_and_keeps_the_labrador() -> None:
    # The 21:38 IST scan: the Fofo registrations at 0.64/0.62 outranked Simba's 0.60.
    meta = {"fofo-4sg": FOFO, "fofo-oea": FOFO, "simba": SIMBA}
    kept, removed = _gate([_c("fofo-4sg", 0.64), _c("fofo-oea", 0.62), _c("simba", 0.60)], meta)
    assert [c.dog_id for c in kept] == ["simba"]
    assert {r.dog_id for r in removed} == {"fofo-4sg", "fofo-oea"}
    r = removed[0]
    assert (r.scan_breed, r.dog_breed) == ("labrador-retriever", "beagle")
    assert r.overlap < SETTINGS.breed_gate_max_overlap and r.score == 0.64


def test_the_owners_breed_label_counts_as_the_dogs_breed() -> None:
    kept, removed = _gate([_c("simba", 0.60)], {"simba": SIMBA_OWNER})
    assert [c.dog_id for c in kept] == ["simba"] and removed == []


def test_the_dog_side_is_the_dogs_breed_not_the_matching_photo() -> None:
    # Simba's one photo that reads indie 0.71 does not matter: the dog's stored
    # breed (averaged over its photos) is Labrador, so a Labrador scan keeps it.
    kept, _ = _gate([_c("simba", 0.56)], {"simba": SIMBA})
    assert [c.dog_id for c in kept] == ["simba"]


@pytest.mark.parametrize(
    ("scan", "scan_indie", "meta"),
    [
        (LAB_SCAN, True, FOFO),  # scan flagged indie or mix
        ([BreedGuess("indie", 0.7), BreedGuess("beagle", 0.2)], False, FOFO),  # scan says indie
        ([BreedGuess("labrador-retriever", 0.55)], False, FOFO),  # scan not confident
        ([], False, FOFO),  # no breed on the scan
        (LAB_SCAN, False, INDIE_DOG),  # the dog is a community dog
        (LAB_SCAN, False, DogMeta(breed_top=[BreedGuess("mixed", 1.0)])),  # owner said mixed
        (LAB_SCAN, False, DogMeta()),  # no breed on file
        (LAB_SCAN, False, DogMeta(breed_top=[BreedGuess("beagle", 0.45)])),  # dog not confident
        (LAB_SCAN, False, DogMeta(breed_top=[BreedGuess("retired-slug", 0.9)])),  # unknown label
    ],
)
def test_indie_mixed_unsure_or_unknown_never_removes(
    scan: list[BreedGuess], scan_indie: bool, meta: DogMeta
) -> None:
    kept, removed = _gate([_c("d", 0.60)], {"d": meta}, scan=scan, scan_indie=scan_indie)
    assert [c.dog_id for c in kept] == ["d"] and removed == []


def test_a_dog_missing_from_the_meta_is_kept() -> None:
    kept, _ = _gate([_c("d", 0.60)], {})
    assert [c.dog_id for c in kept] == ["d"]


def test_a_near_identical_photo_beats_the_breed_model() -> None:
    kept, removed = _gate([_c("fofo", SETTINGS.breed_gate_cosine_override)], {"fofo": FOFO})
    assert [c.dog_id for c in kept] == ["fofo"] and removed == []
    kept, _ = _gate([_c("fofo", SETTINGS.breed_gate_cosine_override - 0.01)], {"fofo": FOFO})
    assert kept == []


def test_enough_overlap_keeps_the_dog() -> None:
    # Fofo's photos with Labrador second (0.30/0.39): a scan like that overlaps.
    scan = [BreedGuess("beagle", 0.61), BreedGuess("labrador-retriever", 0.30)]
    lab_ish = DogMeta(
        breed_top=[BreedGuess("labrador-retriever", 0.66), BreedGuess("beagle", 0.25)]
    )
    kept, _ = _gate([_c("d", 0.6)], {"d": lab_ish}, scan=scan)
    assert [c.dog_id for c in kept] == ["d"]


def test_the_kill_switch_turns_the_gate_off(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("BREED_GATE", "off")
    off = Settings()
    assert off.breed_gate is False
    kept, removed = _gate([_c("fofo", 0.64)], {"fofo": FOFO}, settings=off)
    assert [c.dog_id for c in kept] == ["fofo"] and removed == []
    monkeypatch.setenv("BREED_GATE", "on")
    assert Settings().breed_gate is True


def test_after_the_gate_the_labrador_gets_the_band_it_earns() -> None:
    # Without the beagles the margin is Simba's own: a high band from 0.77 over
    # rivals at ~0.3, where before the beagles' 0.64 made it a question.
    meta = {"fofo": FOFO, "simba": SIMBA, **{f"r{i}": DogMeta() for i in range(4)}}
    ranked = [_c("simba", 0.77), _c("fofo", 0.72)] + [
        _c(f"r{i}", 0.30 - i * 0.01) for i in range(4)
    ]
    assert build_match(ranked, SETTINGS).band != "high"
    kept, _ = _gate(ranked, meta)
    assert build_match(kept, SETTINGS).band == "high"


# --- one row per dog ------------------------------------------------------------


def test_a_dog_registered_twice_is_one_row() -> None:
    same = [1.0, 0.0, 0.0]
    photos = {"4sg": [same, [0.0, 1.0, 0.0]], "oea": [same], "other": [[0.0, 0.0, 1.0]]}
    kept, merged = collapse_duplicates(
        [_c("4sg", 0.7), _c("oea", 0.69), _c("other", 0.5)], photos, SETTINGS
    )
    assert [c.dog_id for c in kept] == ["4sg", "other"]
    assert merged == [("oea", "4sg")]


def test_different_photos_of_lookalikes_are_not_merged() -> None:
    photos = {"a": [[1.0, 0.0]], "b": [[0.87, 0.49]]}  # cosine 0.87, the same-dog max
    kept, merged = collapse_duplicates([_c("a", 0.7), _c("b", 0.69)], photos, SETTINGS)
    assert [c.dog_id for c in kept] == ["a", "b"] and merged == []


def test_a_candidate_without_held_photos_is_kept() -> None:
    kept, _ = collapse_duplicates([_c("a", 0.7), _c("b", 0.6)], {"a": [[1.0, 0.0]]}, SETTINGS)
    assert [c.dog_id for c in kept] == ["a", "b"]


# --- the show floor -------------------------------------------------------------


def test_rows_under_the_show_floor_are_not_shown() -> None:
    match = build_match([_c("a", 0.62), _c("b", 0.54), _c("c", 0.40)], SETTINGS)
    assert [c.dog_id for c in match.candidates] == ["a"]


def test_nothing_over_the_floor_is_no_match() -> None:
    match = build_match([_c("a", 0.54), _c("b", 0.30)], SETTINGS)
    assert match.band == "low" and match.candidates == []


# --- a hand-archived dog --------------------------------------------------------


def test_archived_at_alone_archives_the_dog() -> None:
    from app.admin.firebase import _META_FIELDS, dog_meta_from_doc

    assert "archivedAt" in _META_FIELDS  # the rebuild's select() reads it
    assert (
        dog_meta_from_doc({"status": "active", "archivedAt": "2026-11-21T16:21:58Z"}).active
        is False
    )
    assert dog_meta_from_doc({"status": "active", "archivedAt": None}).active is True
    assert dog_meta_from_doc({"status": "archived"}).active is False
    assert dog_meta_from_doc({}).active is True


def test_the_listener_drops_a_hand_archived_dog() -> None:
    from types import SimpleNamespace

    from app.admin.firebase import _dog_change

    doc = SimpleNamespace(
        id="EkZ",
        exists=True,
        to_dict=lambda: {"status": "active", "archivedAt": "2026-11-21T16:21:58Z"},
    )
    change = _dog_change(SimpleNamespace(type=SimpleNamespace(name="MODIFIED"), document=doc))
    assert change.meta is not None and change.meta.active is False


# --- through the pipeline -------------------------------------------------------


def test_the_pipeline_gates_logs_each_removal_and_reports_the_top(
    caplog: pytest.LogCaptureFixture,
) -> None:
    import logging

    from app.admin.store import InMemoryAdminStore
    from app.pipeline.real import RealPipeline
    from app.search.index import VectorIndex
    from tests.test_pipeline_integration import (
        _DIM,
        RED,
        FakeBreed,
        FakeDetector,
        FakeEmbedder,
        dog_jpeg,
    )

    # The fake classifier calls every photo a Labrador; the override is lifted
    # so a same-tint photo (cosine ~1) can stand in for a lookalike beagle.
    settings = Settings(breed_gate_cosine_override=1.01)
    store = InMemoryAdminStore()
    for dog_id in ("beagle-dog", "lab-dog"):
        store.dog_registrant[dog_id] = "owner-uid"
    pipeline = RealPipeline(
        settings, FakeDetector(), FakeEmbedder(), FakeBreed(), VectorIndex(_DIM), store
    )
    store.images["dogs/beagle-dog/photos/b1.jpg"] = dog_jpeg(RED, seed=1)
    store.images["dogs/lab-dog/photos/l1.jpg"] = dog_jpeg((160, 30, 25), seed=2)
    pipeline.index_photo("beagle-dog", "b1")
    pipeline.index_photo("lab-dog", "l1")
    store.dog_meta["beagle-dog"] = DogMeta(breed_top=[BreedGuess("beagle", 0.9)])
    store.dog_meta["lab-dog"] = DogMeta(breed_top=[BreedGuess("labrador-retriever", 1.0)])
    pipeline.rebuild_index()

    with caplog.at_level(logging.INFO, logger="pawid"):
        result = pipeline.analyze(dog_jpeg(RED, seed=9), None)

    assert [c.dog_id for c in result.match.candidates] == ["lab-dog"]
    gated = [r for r in caplog.records if r.getMessage() == "breed gate removed"]
    assert [(r.dogId, r.dogBreed) for r in gated] == [("beagle-dog", "beagle")]  # type: ignore[attr-defined]
    summary = next(r for r in caplog.records if r.getMessage() == "request")
    assert summary.breedGate == 1  # type: ignore[attr-defined]
    assert summary.top[0][0] == "lab-dog"  # type: ignore[attr-defined]
