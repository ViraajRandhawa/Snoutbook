"""PROOF-OF-CONCEPT probes for the 2026-07-27 bug-hunt session (devlog 002).

**These tests assert the CURRENT, BUGGY behaviour on purpose**, so each defect is
demonstrated rather than argued. They therefore go RED the moment the bug is fixed
— and that redness is the stop signal: **delete this file then, do not "repair" it
to keep the gate green.** Deleting it is the last step of the fix.

Covers, as of 2026-07-28 (two remain; the rest were fixed and deleted):
  * BUG-020 (S3) margin rule vacuous on a one-dog gallery   -> first test
  * BUG-028 (S3) negative cosine still ranked and rendered  -> second test

The header used to label that second one **BUG-016**, which is a different bug
(the "no dogs to compare with yet" copy, since fixed). The negative-cosine
finding had no registry row at all until 2026-07-28 — so the registry read as
though it were handled while only this test knew about it. If you add a probe
here, file the row first: an executable proof with no row is a bug that looks
addressed.

Runs in the fast torch-free gate (faiss only). See docs/07-tracking/bugs.md.
"""

from __future__ import annotations

from io import BytesIO

import numpy as np
import pytest
from PIL import Image

from app.api.schemas import Candidate
from app.config import Settings
from app.pipeline.ranking import aggregate, band_for
from app.search.index import Neighbor

pytest.importorskip("faiss")

from app.admin.store import InMemoryAdminStore  # noqa: E402
from app.pipeline.detection import RawDetection  # noqa: E402
from app.pipeline.real import RealPipeline  # noqa: E402
from app.search.index import VectorIndex  # noqa: E402

SETTINGS = Settings()
_DIM = 8


def dog_jpeg(tint: tuple[int, int, int], seed: int) -> bytes:
    rng = np.random.default_rng(seed)
    noise = rng.integers(0, 70, (160, 200, 3), dtype=np.uint8)
    biased = np.clip(noise.astype(int) + np.array(tint), 0, 255).astype(np.uint8)
    buffer = BytesIO()
    Image.fromarray(biased).save(buffer, format="JPEG", quality=92)
    return buffer.getvalue()


class FakeDetector:
    model_id = "fake-detector"

    def detect(self, image: Image.Image) -> list[RawDetection]:
        return [RawDetection(bbox=(0, 0, image.width, image.height), confidence=0.99)]


class FakeEmbedder:
    model_id = "fake-embedder"
    dim = _DIM

    def embed(self, crop: Image.Image) -> np.ndarray:
        mean = np.asarray(crop.convert("RGB").resize((1, 1)), dtype="float32").reshape(-1)
        vec = np.zeros(_DIM, dtype="float32")
        vec[:3] = mean
        norm = float(np.linalg.norm(vec))
        return vec / norm if norm else vec


class FakeBreed:
    model_id = "fake-breed"

    def raw_probs(self, crop: Image.Image) -> dict[int, float]:
        return {208: 1.0}


def build() -> tuple[RealPipeline, InMemoryAdminStore]:
    store = InMemoryAdminStore()
    return (
        RealPipeline(
            SETTINGS, FakeDetector(), FakeEmbedder(), FakeBreed(), VectorIndex(_DIM), store
        ),
        store,
    )


RED = (170, 20, 20)
GREEN = (20, 170, 20)


# BUG-009's two proofs-of-concept lived here and were deleted on 2026-07-28,
# per this file's contract: they asserted the buggy behaviour, the bug was fixed,
# they went red, and redness is the signal to remove rather than repair.
#
# What replaced them, deliberately at two layers:
#   - tests/test_index_authorization.py — the route refuses a dog you don't own
#     (404, which also declines to confirm the dog exists).
#   - the same file — RealPipeline.index_photo takes no storage path at all now,
#     so the poisoning these PoCs demonstrated has no parameter to travel
#     through, at any layer. That is why the first PoC no longer even compiles.

# --- BUG: soft-signal bonus pushes the reported score above 1.0 ------------


# BUG-012's proof-of-concept lived here and was deleted on 2026-07-28, per this
# file's own contract. The fix taken was this file's own suggested one, not the
# cheaper clamp: `aggregate()` now **orders** on the adjusted score and
# **reports and bands** the raw cosine, which closes BUG-013 in the same move —
# no soft signal can cross a band boundary if the band never sees one.
# Permanent regression tests: test_ranking.py::
#   test_reported_score_is_the_raw_cosine_not_the_adjusted_one
#   test_no_soft_signal_can_move_a_candidate_across_a_band_boundary


def test_poc_margin_rule_is_vacuous_with_one_candidate() -> None:
    """With one dog in the gallery s2 defaults to 0.0, so `margin = s1` and the
    anti-twin margin rule can never fail — `high` rests on the absolute bar alone."""
    settings = Settings()
    only = [Candidate(dogId="d1", score=0.70)]  # exactly at band_high
    assert band_for(only, settings) == "high"


def test_poc_negative_cosine_still_ranks_and_renders() -> None:
    """A wildly dissimilar dog (negative cosine) is still returned as the closest
    candidate; the app renders `(score*100).clamp(0,100)` = 0% similar."""
    settings = Settings()
    ranked = aggregate([Neighbor(photo_id="p", dog_id="d", score=-0.4)], settings)
    assert ranked[0].score == -0.4
    assert band_for(ranked, settings) == "low"
