"""Torch-free integration test of RealPipeline wiring (F010-T4/T5/T7).

Fake detector/embedder/breed + the in-memory store exercise the real orchestration
(gate -> embed -> Firestore write -> FAISS add -> search -> band, plus delete and
boot-rebuild convergence) without downloading any model. Needs faiss + Pillow."""

from __future__ import annotations

from io import BytesIO

import numpy as np
import pytest
from PIL import Image

pytest.importorskip("faiss")

from app.admin.store import InMemoryAdminStore  # noqa: E402
from app.config import Settings  # noqa: E402
from app.pipeline.detection import RawDetection  # noqa: E402
from app.pipeline.real import RealPipeline  # noqa: E402
from app.search.index import VectorIndex  # noqa: E402

SETTINGS = Settings()
_DIM = 8


def dog_jpeg(tint: tuple[int, int, int], seed: int) -> bytes:
    """A noisy image with a per-dog colour bias: sharp enough to pass the gate,
    with a mean colour the fake embedder keys identity on."""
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
        return {208: 1.0}  # labrador — a stable purebred estimate


def build_pipeline(*dog_ids: str) -> tuple[RealPipeline, InMemoryAdminStore]:
    store = InMemoryAdminStore()
    # A dog must exist before anything may be indexed under it (BUG-009): the
    # index path writes via the Admin SDK, which bypasses firestore.rules, so
    # "the dog exists and is yours" is enforced in the service instead.
    for dog_id in dog_ids:
        store.dog_registrant[dog_id] = "owner-uid"
    pipeline = RealPipeline(
        SETTINGS, FakeDetector(), FakeEmbedder(), FakeBreed(), VectorIndex(_DIM), store
    )
    return pipeline, store


RED = (170, 20, 20)
GREEN = (20, 170, 20)


def test_index_then_analyze_ranks_correct_dog_top1() -> None:
    pipeline, store = build_pipeline("red", "green")
    store.images["dogs/red/photos/rp1.jpg"] = dog_jpeg(RED, seed=1)
    store.images["dogs/green/photos/gp1.jpg"] = dog_jpeg(GREEN, seed=2)

    r1 = pipeline.index_photo("red", "rp1")
    pipeline.index_photo("green", "gp1")
    assert r1.indexed is True and r1.breed_written is True
    assert pipeline.index_size == 2

    result = pipeline.analyze(dog_jpeg(RED, seed=99), geohash=None)
    assert result.match.candidates[0].dog_id == "red"
    assert result.match.band in {"high", "mid"}


def test_first_photo_writes_breed_second_does_not() -> None:
    pipeline, store = build_pipeline("red", "green")
    store.images["dogs/red/photos/rp1.jpg"] = dog_jpeg(RED, seed=1)
    store.images["dogs/red/photos/rp2.jpg"] = dog_jpeg(RED, seed=2)

    first = pipeline.index_photo("red", "rp1")
    second = pipeline.index_photo("red", "rp2")

    assert first.breed_written is True
    assert second.breed_written is False
    assert store.dog_breed["red"]["modelId"] == "fake-breed"


def test_reindex_same_photo_is_idempotent() -> None:
    pipeline, store = build_pipeline("red", "green")
    store.images["dogs/red/photos/rp1.jpg"] = dog_jpeg(RED, seed=1)

    pipeline.index_photo("red", "rp1")
    pipeline.index_photo("red", "rp1")

    assert pipeline.index_size == 1


def test_delete_removes_from_index() -> None:
    pipeline, store = build_pipeline("red", "green")
    store.images["dogs/red/photos/rp1.jpg"] = dog_jpeg(RED, seed=1)
    pipeline.index_photo("red", "rp1")

    assert pipeline.delete_photo("red", "rp1").removed is True
    assert pipeline.index_size == 0
    assert pipeline.analyze(dog_jpeg(RED, seed=99), geohash=None).match.band == "low"


def test_boot_rebuild_converges_to_identical_index() -> None:
    pipeline, store = build_pipeline("red", "green")
    store.images["dogs/red/photos/rp1.jpg"] = dog_jpeg(RED, seed=1)
    store.images["dogs/green/photos/gp1.jpg"] = dog_jpeg(GREEN, seed=2)
    pipeline.index_photo("red", "rp1")
    pipeline.index_photo("green", "gp1")

    before = pipeline.analyze(dog_jpeg(RED, seed=5), geohash=None).match.candidates[0].dog_id
    pipeline.rebuild_index()  # kill + cold boot equivalent
    after = pipeline.analyze(dog_jpeg(RED, seed=5), geohash=None).match.candidates[0].dog_id

    assert pipeline.index_size == 2
    assert before == after == "red"


def test_empty_index_is_low_band_not_error() -> None:
    pipeline, _store = build_pipeline("red")
    result = pipeline.analyze(dog_jpeg(RED, seed=1), geohash=None)
    assert result.match.band == "low"
    assert result.match.candidates == []
