"""Unit tests for aggregation, band policy, and soft signals (F010-T7 + policy).

The band tests pin the anti-twin margin rule — two near-identical dogs must
produce a question (mid), never a false 'high' (docs/03-ai/confidence-and-matching)."""

from __future__ import annotations

import pytest

from app.api.schemas import Candidate
from app.config import Settings
from app.pipeline.ranking import (
    BreedGuess,
    DogMeta,
    aggregate,
    band_for,
    breed_agreement,
    build_match,
    geo_proximity,
    separation,
)
from app.search.index import Neighbor

SETTINGS = Settings()


def _n(dog_id: str, score: float) -> Neighbor:
    return Neighbor(photo_id=f"{dog_id}-p{score}", dog_id=dog_id, score=score)


def test_aggregate_takes_per_dog_max() -> None:
    neighbors = [_n("A", 0.9), _n("A", 0.7), _n("B", 0.6)]
    candidates = aggregate(neighbors, SETTINGS)
    assert [(c.dog_id, c.score) for c in candidates] == [("A", 0.9), ("B", 0.6)]


def test_aggregate_empty_is_empty() -> None:
    assert aggregate([], SETTINGS) == []


def test_band_high_needs_score_and_margin() -> None:
    candidates = [Candidate(dogId="A", score=0.85), Candidate(dogId="B", score=0.50)]
    assert band_for(candidates, SETTINGS) == "high"


def test_band_high_score_without_margin_is_mid() -> None:
    # Anti-twin clause: two dogs both ~0.85 -> a question, not an assertion.
    candidates = [Candidate(dogId="A", score=0.85), Candidate(dogId="B", score=0.83)]
    assert band_for(candidates, SETTINGS) == "mid"


def test_band_mid_by_score() -> None:
    candidates = [Candidate(dogId="A", score=0.65)]
    assert band_for(candidates, SETTINGS) == "mid"


def test_band_low_when_weak_or_empty() -> None:
    assert band_for([Candidate(dogId="A", score=0.40)], SETTINGS) == "low"
    assert band_for([], SETTINGS) == "low"


def test_band_small_gallery_decides_on_the_absolute_score_alone() -> None:
    """The regression this whole change exists for (BUG-008).

    One registered dog, a second photo of it scoring 0.71: the old 0.80 bar made
    that "uncertain" and anything weaker "nobody knows this dog", which is what
    the field test kept hitting. With too few competitors to characterise, the
    absolute route decides — and it is now calibrated to real same-dog scores.
    """
    assert band_for([Candidate(dogId="A", score=0.71)], SETTINGS) == "high"
    assert band_for([Candidate(dogId="A", score=0.60)], SETTINGS) == "mid"
    assert band_for([Candidate(dogId="A", score=0.30)], SETTINGS) == "low"


def _field(top: float, *others: float) -> list[Candidate]:
    return [Candidate(dogId="top", score=top)] + [
        Candidate(dogId=f"o{i}", score=s) for i, s in enumerate(others)
    ]


def test_band_large_gallery_also_requires_standing_out() -> None:
    # Same 0.85 top score, two different fields. Against a field that all looks
    # roughly this similar, 0.85 is not evidence of anything.
    assert band_for(_field(0.85, 0.20, 0.18, 0.15, 0.10), SETTINGS) == "high"
    assert band_for(_field(0.85, 0.72, 0.71, 0.70, 0.69), SETTINGS) == "mid"


def test_band_separation_cannot_crown_a_uniformly_weak_field() -> None:
    # Top stands far above the crowd, but 0.40 absolute is below band_floor:
    # standing out among bad answers is not a match (the ADR-0019 interlock).
    assert band_for(_field(0.40, 0.05, 0.04, 0.03, 0.02), SETTINGS) == "low"


def test_separation_abstains_below_the_minimum_field_size() -> None:
    assert separation(_field(0.9, 0.2, 0.1), SETTINGS) is None  # 2 competitors
    assert separation(_field(0.9, 0.2, 0.1, 0.1), SETTINGS) is not None


def test_separation_is_unchanged_by_a_shift_in_embedder_scale() -> None:
    """Why the normalized route exists: it reads the same on an embedder whose
    cosines all sit higher, where a fixed threshold would silently change meaning."""
    baseline = separation(_field(0.80, 0.40, 0.38, 0.36, 0.34), SETTINGS)
    assert baseline is not None
    # An embedder that compresses everything into the top half of the range.
    shifted = separation(_field(0.90, 0.70, 0.69, 0.68, 0.67), SETTINGS)
    assert shifted is not None
    assert shifted == pytest.approx(baseline, abs=0.02)


def test_build_match_shows_no_row_under_the_show_floor() -> None:
    # ADR-0035 supersedes ADR-0020 here: a 0.4 "closest dog" was a stranger
    # more often than not, so it is no longer offered; the app says "No match".
    match = build_match([Candidate(dogId="A", score=0.4)], SETTINGS)
    assert match.band == "low"
    assert match.candidates == []


def test_build_match_still_surfaces_a_low_band_row_over_the_floor() -> None:
    # A low band from a thin margin keeps its rows when they clear the floor.
    match = build_match(
        [Candidate(dogId="A", score=0.60), Candidate(dogId="B", score=0.59)], SETTINGS
    )
    assert [c.dog_id for c in match.candidates] == ["A", "B"]


def test_build_match_empty_only_when_nothing_ranked() -> None:
    # The one honest no-candidate case: an empty index / no neighbors at all.
    match = build_match([], SETTINGS)
    assert match.band == "low"
    assert match.candidates == []


def test_build_match_caps_candidates_at_three() -> None:
    cands = [Candidate(dogId=f"d{i}", score=0.9 - i * 0.01) for i in range(5)]
    # aggregate isn't needed; feed candidates straight to build_match via a high top.
    match = build_match(cands, SETTINGS)
    assert len(match.candidates) == 3


def test_breed_agreement_bounds() -> None:
    scan = [BreedGuess("indie", 0.7), BreedGuess("labrador-retriever", 0.2)]
    assert breed_agreement(scan, []) == 0.0
    assert breed_agreement([], scan) == 0.0
    full = breed_agreement(scan, scan)
    assert 0.0 <= full <= 1.0
    # Overlapping labels contribute min-confidence mass.
    assert full == pytest.approx(min(0.7, 0.7) + min(0.2, 0.2))


def test_geo_proximity_tiers() -> None:
    assert geo_proximity("tdr1v", "tdr1v", SETTINGS) == 1.0  # same cell
    assert geo_proximity("tdr1v", "tdr1y", SETTINGS) == 0.5  # 4.8 km apart
    assert geo_proximity("tdr1v", "ttnfu", SETTINGS) == 0.0  # Bengaluru vs Delhi


def test_geo_proximity_survives_a_cell_boundary() -> None:
    """The bug the prefix proxy had: adjacent cells whose 4th character differs.

    ``tdr1y`` and ``tdr4n`` are 4.9 km apart — nearer than many pairs that *do*
    share a prefix — but agree on only three characters, so the old
    shared-4-character rule called them unrelated.
    """
    assert geo_proximity("tdr1y", "tdr4n", SETTINGS) == 0.5


def test_geo_proximity_absent_or_malformed_is_no_signal() -> None:
    # Never a penalty: dogs registered before location capture have no geohash,
    # and an unparseable value from an untrusted client must behave the same.
    assert geo_proximity(None, "tdr1v", SETTINGS) == 0.0
    assert geo_proximity("tdr1v", None, SETTINGS) == 0.0
    assert geo_proximity("tdr1v", "not-a-geohash!", SETTINGS) == 0.0
    assert geo_proximity("", "tdr1v", SETTINGS) == 0.0


def test_geo_weight_nudges_a_nearby_dog_ahead() -> None:
    """w_geo is live by default (2026-07-26) — a near dog outranks a marginally
    better-scoring far one, which is the whole point of the signal."""
    neighbors = [_n("far", 0.80), _n("near", 0.78)]
    meta = {"far": DogMeta(geohash="ttnfu"), "near": DogMeta(geohash="tdr1v")}
    ranked = aggregate(neighbors, SETTINGS, scan_geohash="tdr1v", dog_meta=meta)
    assert ranked[0].dog_id == "near"
    assert ranked[0].nearby is True
    assert ranked[1].nearby is False


def test_geo_cannot_overturn_a_clearly_better_visual_match() -> None:
    """The ADR-0008 bound: soft signals nudge, they never manufacture a match.
    0.10 of cosine is more than every weight combined can move."""
    neighbors = [_n("far", 0.90), _n("near", 0.78)]
    meta = {"far": DogMeta(geohash="ttnfu"), "near": DogMeta(geohash="tdr1v")}
    ranked = aggregate(neighbors, SETTINGS, scan_geohash="tdr1v", dog_meta=meta)
    assert ranked[0].dog_id == "far"


def test_nearby_is_unknown_without_a_location_on_either_side() -> None:
    ranked = aggregate([_n("A", 0.8)], SETTINGS, scan_geohash="tdr1v", dog_meta={})
    assert ranked[0].nearby is None
    ranked = aggregate([_n("A", 0.8)], SETTINGS, dog_meta={"A": DogMeta(geohash="tdr1v")})
    assert ranked[0].nearby is None


def test_soft_weights_stay_within_the_normative_bound() -> None:
    # w_breed + w_geo <= 0.10 is normative (confidence-and-matching.md). A config
    # change that breaks it should break this test, not a field test.
    assert SETTINGS.soft_weight_sum <= 0.10


def test_breed_agreement_nudges_a_matching_dog_ahead() -> None:
    """w_breed is live by default as of 2026-07-28. Between two dogs the embedder
    can barely separate, the one whose breed agrees with the scan goes first."""
    neighbors = [_n("A", 0.80), _n("B", 0.78)]
    meta = {"B": DogMeta(breed_top=[BreedGuess("indie", 1.0)])}
    scan_breed = [BreedGuess("indie", 1.0)]

    ranked = aggregate(neighbors, SETTINGS, scan_breed=scan_breed, dog_meta=meta)

    assert ranked[0].dog_id == "B"


def test_breed_cannot_overturn_a_clearly_better_visual_match() -> None:
    """The same ADR-0008 bound geography lives under. Breed is the weaker of the
    two signals on purpose — a wrong breed guess on an Indie must not be able to
    hand the scan to the wrong dog."""
    neighbors = [_n("A", 0.90), _n("B", 0.78)]
    meta = {"B": DogMeta(breed_top=[BreedGuess("indie", 1.0)])}

    ranked = aggregate(neighbors, SETTINGS, scan_breed=[BreedGuess("indie", 1.0)], dog_meta=meta)

    assert ranked[0].dog_id == "A"


def test_no_soft_signal_combination_can_manufacture_a_high_band() -> None:
    """The property that makes shipping an unvalidated w_breed safe.

    Both weights, both at full agreement, on a dog whose raw similarity sits
    below the `high` bar: the band must still refuse to assert. Soft signals
    reorder candidates; they are not allowed to promote one into a claim about
    identity (ADR-0008, ADR-0010).
    """
    below_bar = SETTINGS.band_high - SETTINGS.soft_weight_sum - 0.001
    neighbors = [_n("A", below_bar)]
    meta = {"A": DogMeta(breed_top=[BreedGuess("indie", 1.0)], geohash="tdr1v")}

    ranked = aggregate(
        neighbors,
        SETTINGS,
        scan_breed=[BreedGuess("indie", 1.0)],
        scan_geohash="tdr1v",
        dog_meta=meta,
    )

    assert ranked[0].score < SETTINGS.band_high
    assert band_for(ranked, SETTINGS) != "high"


def test_reported_score_is_the_raw_cosine_not_the_adjusted_one() -> None:
    """BUG-012: soft bonuses used to be added into the *reported* score, so a
    same-cell geo match rendered as "100% match" — a claim produced by location
    rather than by looking at the dog."""
    meta = {"A": DogMeta(breed_top=[BreedGuess("indie", 1.0)], geohash="tdr1v")}

    ranked = aggregate(
        [_n("A", 0.99)],
        SETTINGS,
        scan_breed=[BreedGuess("indie", 1.0)],
        scan_geohash="tdr1v",
        dog_meta=meta,
    )

    assert ranked[0].score == 0.99
    assert 0.0 <= ranked[0].score <= 1.0


def test_no_soft_signal_can_move_a_candidate_across_a_band_boundary() -> None:
    """BUG-013, as an invariant rather than a weight choice.

    The live repro: an **unregistered** Labrador at 0.5541 raw was carried to
    0.6141 by `w_geo` alone, across `band_mid` (0.55), so the app said "Possible
    match — this might be someone we know" about a stranger. Bands read the raw
    cosine now, so no combination of soft signals can do this at any boundary.
    """
    below_mid = SETTINGS.band_mid - 0.001
    meta = {"A": DogMeta(breed_top=[BreedGuess("indie", 1.0)], geohash="tdr1v")}

    ranked = aggregate(
        [_n("A", below_mid)],
        SETTINGS,
        scan_breed=[BreedGuess("indie", 1.0)],
        scan_geohash="tdr1v",
        dog_meta=meta,
    )

    assert ranked[0].score == pytest.approx(below_mid)
    assert band_for(ranked, SETTINGS) == "low"


def test_soft_signals_still_decide_the_order() -> None:
    """The capability ADR-0008 actually asked for survives the fix: between two
    dogs the embedder can barely separate, the nearer/breed-matching one leads —
    it just doesn't get a louder *claim* out of it."""
    neighbors = [_n("far", 0.80), _n("near", 0.78)]
    meta = {"far": DogMeta(geohash="ttnfu"), "near": DogMeta(geohash="tdr1v")}

    ranked = aggregate(neighbors, SETTINGS, scan_geohash="tdr1v", dog_meta=meta)

    assert ranked[0].dog_id == "near"
    # ...reported at its own honest similarity, not an inflated one.
    assert ranked[0].score == 0.78


def test_a_dog_stored_indie_agrees_with_a_scan_that_reads_mixed() -> None:
    assert breed_agreement([BreedGuess("mixed", 0.7)], [BreedGuess("indie", 0.9)]) == (
        pytest.approx(0.7)
    )
    assert breed_agreement([BreedGuess("mixed", 0.7)], [BreedGuess("pug", 0.9)]) == 0.0


def test_breed_signal_is_bounded_by_the_scan_s_own_confidence() -> None:
    """A registrant-confirmed label arrives at confidence 1.0, but agreement takes
    the `min` of the two sides — so an unsure scan still yields an unsure signal,
    and a human's certainty cannot inflate the model's."""
    unsure = breed_agreement([BreedGuess("indie", 0.2)], [BreedGuess("indie", 1.0)])
    sure = breed_agreement([BreedGuess("indie", 0.9)], [BreedGuess("indie", 1.0)])

    assert unsure == pytest.approx(0.2)
    assert sure == pytest.approx(0.9)
