"""PROOF-OF-CONCEPT probes for the 2026-07-27 bug-hunt session (devlog 002).

**These tests assert the CURRENT, BUGGY behaviour on purpose**, so each defect is
demonstrated rather than argued. They therefore go RED the moment the bug is fixed
— and that redness is the stop signal: **delete this file then, do not "repair" it
to keep the gate green.** Deleting it is the last step of the fix.

Covers, in order:
  * BUG-009 (S1) index endpoints have no authorization      -> first two tests
  * BUG-012 (S2) score escapes the 0..1 contract            -> third test
  * BUG-020 (S3) margin rule vacuous on a one-dog gallery   -> fourth test
  * BUG-016 (S3) negative cosine still ranked and rendered  -> fifth test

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


# --- BUG: index poisoning — storagePath is unconstrained -------------------


def test_poc_any_storage_path_can_be_bound_to_any_dog() -> None:
    """An attacker-supplied storagePath pointing at ANOTHER dog's photo is
    accepted and indexed under the attacker's chosen dogId. A later scan of the
    victim's dog then returns the attacker's dogId as the top candidate."""
    pipeline, store = build()
    # Victim's real photo, uploaded by the victim under their own dog.
    store.images["dogs/victim/photos/p1.jpg"] = dog_jpeg(RED, seed=1)

    # Attacker indexes the VICTIM's storage object under the ATTACKER's dog id.
    result = pipeline.index_photo("attacker-dog", "poison1", "dogs/victim/photos/p1.jpg")
    assert result.indexed is True  # no ownership/path check rejects this

    # A scan of the victim's dog now surfaces the attacker's dog.
    scan = pipeline.analyze(dog_jpeg(RED, seed=99), geohash=None)
    assert scan.match.candidates[0].dog_id == "attacker-dog"


def test_poc_index_creates_firestore_docs_for_nonexistent_dog() -> None:
    """index_photo writes through the Admin SDK, which bypasses firestore.rules.
    A dogId that does not exist is happily written to (set(merge=True) creates)."""
    pipeline, store = build()
    store.images["anything.jpg"] = dog_jpeg(GREEN, seed=3)

    pipeline.index_photo("dog-that-does-not-exist", "p1", "anything.jpg")

    assert "p1" in store.photos  # photo doc created
    assert "dog-that-does-not-exist" in store.dog_breed  # dog doc created


# --- BUG: soft-signal bonus pushes the reported score above 1.0 ------------


# BUG-012's proof-of-concept lived here and was deleted on 2026-07-28, per this
# file's own contract: it asserted the buggy behaviour, the bug was fixed
# (`aggregate()` now clamps the adjusted score to <= 1.0), so it went red and the
# redness was the signal to remove it rather than repair it. The permanent
# regression test is test_ranking.py::test_score_never_escapes_the_0_to_1_contract.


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
