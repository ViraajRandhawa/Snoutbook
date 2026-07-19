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


def test_build_match_hides_candidates_on_low() -> None:
    match = build_match([Candidate(dogId="A", score=0.4)], SETTINGS)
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
    assert geo_proximity("tdr1y", "tdr1y") == 1.0
    assert geo_proximity("tdr1y", "tdr1z") == 0.5  # shared 4-char prefix
    assert geo_proximity("tdr1y", "9q8yy") == 0.0
    assert geo_proximity(None, "tdr1y") == 0.0


def test_soft_weight_can_nudge_but_is_off_by_default() -> None:
    neighbors = [_n("A", 0.80), _n("B", 0.78)]
    meta = {"B": DogMeta(breed_top=[BreedGuess("indie", 1.0)])}
    scan_breed = [BreedGuess("indie", 1.0)]

    # Default weights (0): pure embedding order, A ahead.
    default = aggregate(neighbors, SETTINGS, scan_breed=scan_breed, dog_meta=meta)
    assert default[0].dog_id == "A"

    # With w_breed at its max bound, B's breed agreement lifts it past A.
    weighted = Settings(w_breed=0.10)
    nudged = aggregate(neighbors, weighted, scan_breed=scan_breed, dog_meta=meta)
    assert nudged[0].dog_id == "B"
