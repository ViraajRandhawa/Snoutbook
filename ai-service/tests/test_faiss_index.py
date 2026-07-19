"""Unit tests for the FAISS VectorIndex bookkeeping (F010-T7).

Skipped when faiss isn't installed (the fast, torch-free gate); run in the full
runtime image."""

from __future__ import annotations

import pytest

pytest.importorskip("faiss")

from app.search.index import VectorIndex  # noqa: E402


def _unit(*values: float) -> list[float]:
    import numpy as np

    vec = np.asarray(values, dtype="float32")
    return (vec / np.linalg.norm(vec)).tolist()


def test_add_and_search_top1() -> None:
    index = VectorIndex(dim=3)
    index.add("pA", "dogA", _unit(1, 0, 0))
    index.add("pB", "dogB", _unit(0, 1, 0))

    hits = index.search(_unit(0.9, 0.1, 0), k=5)

    assert hits[0].dog_id == "dogA"
    assert index.size == 2


def test_reindex_same_photo_does_not_duplicate() -> None:
    index = VectorIndex(dim=3)
    index.add("pA", "dogA", _unit(1, 0, 0))
    index.add("pA", "dogA", _unit(0, 1, 0))  # overwrite, same photoId

    assert index.size == 1
    assert index.search(_unit(0, 1, 0), k=1)[0].score == pytest.approx(1.0, abs=1e-5)


def test_remove_makes_photo_unmatchable() -> None:
    index = VectorIndex(dim=3)
    index.add("pA", "dogA", _unit(1, 0, 0))
    assert index.remove("pA") is True
    assert index.size == 0
    assert index.search(_unit(1, 0, 0), k=1) == []
    assert index.remove("pA") is False  # already gone


def test_empty_index_returns_no_hits() -> None:
    assert VectorIndex(dim=3).search(_unit(1, 0, 0), k=5) == []


def test_rebuild_reconstructs_index() -> None:
    records = [("pA", "dogA", _unit(1, 0, 0)), ("pB", "dogB", _unit(0, 1, 0))]
    index = VectorIndex(dim=3)
    index.rebuild(records)

    assert index.size == 2
    assert index.search(_unit(1, 0, 0), k=1)[0].dog_id == "dogA"
