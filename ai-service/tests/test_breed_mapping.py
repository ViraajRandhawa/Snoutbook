"""Unit tests for the breed mapping + Indie heuristic (F009-T5).

Each heuristic rule in isolation, plus the AC5 guarantee that no raw model label
can leak to a client."""

from __future__ import annotations

import pytest

from app.config import Settings
from app.pipeline.breed import estimate_breed
from app.pipeline.breed_labels import (
    DISPLAY_GROUP,
    DOG_CLASS_INDICES,
    LABEL_SPACE,
    RAW_TO_DISPLAY,
)

SETTINGS = Settings()
MODEL_ID = "breed-imagenet-dogclasses-v1"


def probs(**by_index: float) -> dict[int, float]:
    return {int(idx): value for idx, value in by_index.items()}


def test_purebred_labrador_passes_through() -> None:
    breed = estimate_breed(probs(**{"208": 0.9, "207": 0.1}), SETTINGS, MODEL_ID)
    assert breed.indie_or_mix is False
    assert breed.top[0].label == "labrador-retriever"


def test_indie_promoted_by_trigger_mass() -> None:
    # Dingo mass — the classic Indie misclassification.
    breed = estimate_breed(probs(**{"273": 0.8, "208": 0.2}), SETTINGS, MODEL_ID)
    assert breed.indie_or_mix is True
    assert breed.top[0].label == "indie"


def test_flat_distribution_reads_mixed_not_indie() -> None:
    # All one group, no trigger mass, but top-1 < 0.35 -> flat -> unsure.
    breed = estimate_breed(probs(**{"208": 0.34, "207": 0.33, "205": 0.33}), SETTINGS, MODEL_ID)
    assert breed.indie_or_mix is True
    assert breed.top[0].label == "mixed"
    assert breed.top[0].confidence == pytest.approx(0.66)
    assert [label.label for label in breed.top].count("indie") == 0


def test_group_spread_reads_mixed_not_indie() -> None:
    # top-1 >= 0.35, no trigger mass, but top-3 span three groups -> unsure.
    breed = estimate_breed(probs(**{"208": 0.40, "151": 0.35, "231": 0.25}), SETTINGS, MODEL_ID)
    assert breed.indie_or_mix is True
    assert breed.top[0].label == "mixed"


def test_breed_output_is_capped_and_never_lists_indie_twice() -> None:
    breed = estimate_breed(probs(**{"273": 0.5, "253": 0.3, "208": 0.2}), SETTINGS, MODEL_ID)
    assert len(breed.top) <= SETTINGS.breed_top_k
    assert [label.label for label in breed.top].count("indie") == 1


def test_no_raw_label_can_leak() -> None:
    # Spread mass across every dog class; every emitted label must be curated.
    uniform = {idx: 1.0 / len(DOG_CLASS_INDICES) for idx in DOG_CLASS_INDICES}
    breed = estimate_breed(uniform, SETTINGS, MODEL_ID)
    for label in breed.top:
        assert label.label in LABEL_SPACE


def test_mapping_table_is_complete() -> None:
    # Every dog class maps to a display id; every display id has a group.
    for idx in DOG_CLASS_INDICES:
        assert idx in RAW_TO_DISPLAY
    for display_id in set(RAW_TO_DISPLAY.values()):
        assert display_id in DISPLAY_GROUP
    assert set(DISPLAY_GROUP) >= LABEL_SPACE
