"""Area + breed first, and archived dogs never match (ADR-0029, round 3).

The ranking half is pure; the pipeline half reuses the torch-free fakes of
test_pipeline_integration.py so the rebuild filter and the dog-removal route run
through the real orchestration.
"""

from __future__ import annotations

import pytest

from app.config import Settings
from app.pipeline.ranking import (
    BreedGuess,
    DogMeta,
    aggregate,
    band_for,
    breed_compatible,
    prior_dogs,
)
from app.search.index import Neighbor

SETTINGS = Settings()
HOME = "tdr1y"  # a Bengaluru cell
AWAY = "ttnfv"  # a Delhi cell, ~1700 km off

LAB = [BreedGuess("labrador-retriever", 0.9)]
BEAGLE = [BreedGuess("beagle", 0.8)]
INDIE = [BreedGuess("indie", 0.7), BreedGuess("basenji", 0.2)]


def _n(dog_id: str, score: float) -> Neighbor:
    return Neighbor(photo_id=f"{dog_id}-{score}", dog_id=dog_id, score=score)


# --- breed compatibility: narrows, never wrongly excludes --------------------


def test_disjoint_pure_breeds_are_incompatible() -> None:
    assert breed_compatible(LAB, False, DogMeta(breed_top=BEAGLE)) is False


def test_a_shared_label_anywhere_in_the_top3_is_compatible() -> None:
    scan = [BreedGuess("beagle", 0.4), BreedGuess("labrador-retriever", 0.3)]
    assert breed_compatible(scan, False, DogMeta(breed_top=LAB)) is True


@pytest.mark.parametrize(
    ("scan", "scan_indie", "meta"),
    [
        ([], False, DogMeta(breed_top=BEAGLE)),  # scan has no breed
        (LAB, False, DogMeta()),  # dog has no breed on file
        (LAB, True, DogMeta(breed_top=BEAGLE)),  # scan flagged indie/mix
        (LAB, False, DogMeta(breed_top=BEAGLE, indie_or_mix=True)),  # dog flagged
        (INDIE, False, DogMeta(breed_top=BEAGLE)),  # scan says indie
        (LAB, False, DogMeta(breed_top=[BreedGuess("mixed", 1.0)])),  # owner said mixed
    ],
)
def test_unknown_or_indie_on_either_side_is_compatible(
    scan: list[BreedGuess], scan_indie: bool, meta: DogMeta
) -> None:
    assert breed_compatible(scan, scan_indie, meta) is True


# --- the prior set ------------------------------------------------------------


def _gallery() -> dict[str, DogMeta]:
    return {
        "home-lab": DogMeta(breed_top=LAB, geohash=HOME),
        "home-beagle": DogMeta(breed_top=BEAGLE, geohash=HOME),
        "away-lab": DogMeta(breed_top=LAB, geohash=AWAY),
        "home-lab-archived": DogMeta(breed_top=LAB, geohash=HOME, active=False),
        "no-location-lab": DogMeta(breed_top=LAB),
    }


def test_prior_is_area_and_breed_and_active() -> None:
    prior = prior_dogs(
        _gallery(), SETTINGS, scan_breed=LAB, scan_indie_or_mix=False, scan_geohash=HOME
    )
    assert prior == {"home-lab"}


def test_without_location_the_prior_is_breed_alone() -> None:
    prior = prior_dogs(
        _gallery(), SETTINGS, scan_breed=LAB, scan_indie_or_mix=False, scan_geohash=None
    )
    assert prior == {"home-lab", "away-lab", "no-location-lab"}


def test_without_breed_the_prior_is_area_alone() -> None:
    prior = prior_dogs(
        _gallery(), SETTINGS, scan_breed=[], scan_indie_or_mix=False, scan_geohash=HOME
    )
    assert prior == {"home-lab", "home-beagle"}


def test_no_signal_means_no_prior() -> None:
    assert (
        prior_dogs(_gallery(), SETTINGS, scan_breed=[], scan_indie_or_mix=False, scan_geohash=None)
        is None
    )
    # A malformed cell is no location, never an exception.
    assert (
        prior_dogs(_gallery(), SETTINGS, scan_breed=[], scan_indie_or_mix=False, scan_geohash="!!")
        is None
    )


# --- ordering -----------------------------------------------------------------


def test_archived_dogs_never_appear() -> None:
    meta = {"gone": DogMeta(active=False), "here": DogMeta()}
    ranked = aggregate([_n("gone", 0.95), _n("here", 0.6)], SETTINGS, dog_meta=meta)
    assert [c.dog_id for c in ranked] == ["here"]


def test_a_prior_dog_goes_first_when_an_outsider_leads_it_by_less_than_w_prior() -> None:
    lead = SETTINGS.w_prior / 2
    ranked = aggregate(
        [_n("outsider", 0.70 + lead), _n("local", 0.70)],
        SETTINGS,
        prior=frozenset({"local"}),
    )
    assert [c.dog_id for c in ranked] == ["local", "outsider"]
    # Reported scores stay the raw cosine.
    assert ranked[0].score == 0.70


def test_an_outsider_far_ahead_stays_first() -> None:
    lead = SETTINGS.w_prior + 0.05
    ranked = aggregate(
        [_n("outsider", 0.65 + lead), _n("local", 0.65)],
        SETTINGS,
        prior=frozenset({"local"}),
    )
    assert ranked[0].dog_id == "outsider"


def test_below_the_floor_nothing_is_preferred() -> None:
    low = SETTINGS.prior_floor - 0.05
    ranked = aggregate(
        [_n("outsider", low + 0.01), _n("local", low)],
        SETTINGS,
        prior=frozenset({"local"}),
    )
    assert ranked[0].dog_id == "outsider"


def test_preferring_a_local_dog_can_never_make_a_high_band() -> None:
    # The local dog is shown first with a lower raw score than the outsider:
    # the margin goes negative, so the band can be a question at most.
    s = SETTINGS.band_high + 0.02
    ranked = aggregate(
        [_n("outsider", s + 0.01), _n("local", s)],
        SETTINGS,
        prior=frozenset({"local"}),
    )
    assert ranked[0].dog_id == "local"
    assert band_for(ranked, SETTINGS) != "high"


# --- the index ------------------------------------------------------------------

faiss = pytest.importorskip("faiss")

from app.search.index import VectorIndex  # noqa: E402


def _unit(*values: float) -> list[float]:
    import math

    norm = math.sqrt(sum(v * v for v in values))
    return [v / norm for v in values]


def test_search_adds_prior_dogs_below_the_global_top_k() -> None:
    index = VectorIndex(2)
    for i in range(5):
        index.add(f"far{i}", f"far-dog-{i}", _unit(1.0, 0.01 * i))
    index.add("near", "near-dog", _unit(0.2, 1.0))

    plain = index.search(_unit(1.0, 0.0), 3)
    assert "near-dog" not in {n.dog_id for n in plain}

    wide = index.search(_unit(1.0, 0.0), 3, also_from=frozenset({"near-dog"}), also_k=2)
    assert [n.dog_id for n in wide][:3] == [n.dog_id for n in plain]
    assert wide[-1].dog_id == "near-dog"
    assert [n.score for n in wide] == sorted((n.score for n in wide), reverse=True)


def test_remove_dog_drops_every_photo() -> None:
    index = VectorIndex(2)
    index.add("a1", "a", _unit(1, 0))
    index.add("a2", "a", _unit(1, 0.1))
    index.add("b1", "b", _unit(0, 1))
    assert index.remove_dog("a") == 2
    assert {n.dog_id for n in index.search(_unit(1, 0), 5)} == {"b"}


# --- the pipeline ---------------------------------------------------------------

from tests.test_pipeline_integration import GREEN, RED, build_pipeline, dog_jpeg  # noqa: E402


def _two_dogs():  # type: ignore[no-untyped-def]
    pipeline, store = build_pipeline("red", "green")
    store.images["dogs/red/photos/rp1.jpg"] = dog_jpeg(RED, seed=1)
    store.images["dogs/green/photos/gp1.jpg"] = dog_jpeg(GREEN, seed=2)
    pipeline.index_photo("red", "rp1")
    pipeline.index_photo("green", "gp1")
    return pipeline, store


def test_an_archived_dog_is_left_out_of_the_rebuild() -> None:
    pipeline, store = _two_dogs()
    store.dog_meta["red"] = DogMeta(active=False)

    pipeline.rebuild_index()

    assert pipeline.index_size == 1
    ids = [c.dog_id for c in pipeline.analyze(dog_jpeg(RED, seed=9), None).match.candidates]
    assert "red" not in ids


def test_remove_dog_takes_it_out_now_and_a_restore_brings_it_back() -> None:
    pipeline, store = _two_dogs()

    assert pipeline.remove_dog("red").removed is True
    ids = [c.dog_id for c in pipeline.analyze(dog_jpeg(RED, seed=9), None).match.candidates]
    # Green is the only dog left and looks nothing like red: under the show
    # floor (ADR-0035), so no row at all rather than a stranger.
    assert "red" not in ids

    # Restored in Firestore (status back to active): the next rebuild re-reads it.
    pipeline.rebuild_index()
    top = pipeline.analyze(dog_jpeg(RED, seed=9), None).match.candidates[0].dog_id
    assert top == "red"


def test_a_photo_added_to_an_archived_dog_is_not_searchable() -> None:
    pipeline, store = build_pipeline("red")
    store.dog_meta["red"] = DogMeta(active=False)
    store.images["dogs/red/photos/rp1.jpg"] = dog_jpeg(RED, seed=1)

    pipeline.index_photo("red", "rp1")

    assert pipeline.index_size == 0


def test_the_scan_reads_no_dog_meta_from_the_store() -> None:
    pipeline, store = _two_dogs()

    def boom(dog_ids: list[str]) -> dict[str, DogMeta]:
        raise AssertionError("scan path read Firestore")

    store.get_dog_meta = boom  # type: ignore[method-assign]
    result = pipeline.analyze(dog_jpeg(RED, seed=9), geohash=HOME)
    assert result.match.candidates[0].dog_id == "red"


# --- the route --------------------------------------------------------------------


def test_dog_index_delete_route_is_owner_only() -> None:
    from tests.test_index_authorization import ATTACKER, OWNER, build, client_as

    pipeline, _ = build()
    pipeline.index_photo("victim-dog", "p1")
    assert pipeline.index_size == 1

    stranger = client_as(ATTACKER, pipeline).delete("/v1/dogs/victim-dog/index")
    assert stranger.status_code == 404
    assert pipeline.index_size == 1

    owner = client_as(OWNER, pipeline).delete("/v1/dogs/victim-dog/index")
    assert owner.status_code == 200 and owner.json() == {"removed": True}
    assert pipeline.index_size == 0
