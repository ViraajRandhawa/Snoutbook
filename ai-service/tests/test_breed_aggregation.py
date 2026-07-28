"""Multi-photo breed aggregation (F-009, the registration path).

Exercises ``RealPipeline.breed_from_photos`` with controllable fake stages, so
the aggregation *rule* — average the raw distributions, skip what the gate turns
away, fail only when nothing survives — is pinned independently of whichever
classifier is active. The rule is what the registration suggestion rests on:
which photos contributed, and how disagreement between them resolves.
"""

from __future__ import annotations

from io import BytesIO

import numpy as np
import pytest
from PIL import Image

pytest.importorskip("faiss")

from app.admin.store import InMemoryAdminStore  # noqa: E402
from app.config import Settings  # noqa: E402
from app.errors import LowQuality, NoDogDetected  # noqa: E402
from app.pipeline.detection import RawDetection  # noqa: E402
from app.pipeline.real import RealPipeline  # noqa: E402
from app.search.index import VectorIndex  # noqa: E402

SETTINGS = Settings()
_DIM = 8

# Raw ImageNet indices with known display mappings (breed_labels.py).
LABRADOR = 208
GOLDEN = 207
BEAGLE = 162
DINGO = 273  # an INDIE_TRIGGER index
BASENJI = 253  # likewise


def sharp_jpeg(seed: int = 1) -> bytes:
    rng = np.random.default_rng(seed)
    array = rng.integers(0, 256, (160, 200, 3), dtype=np.uint8)
    buffer = BytesIO()
    Image.fromarray(array).save(buffer, format="JPEG", quality=92)
    return buffer.getvalue()


class FakeDetector:
    model_id = "fake-detector"

    def detect(self, image: Image.Image) -> list[RawDetection]:
        return [RawDetection(bbox=(0, 0, image.width, image.height), confidence=0.99)]


class BlindDetector:
    """Finds nothing — every photo trips NO_DOG_DETECTED at the gate."""

    model_id = "blind-detector"

    def detect(self, image: Image.Image) -> list[RawDetection]:
        return []


class FakeEmbedder:
    model_id = "fake-embedder"
    dim = _DIM

    def embed(self, crop: Image.Image) -> np.ndarray:
        return np.ones(_DIM, dtype="float32") / np.sqrt(_DIM)


class ScriptedBreed:
    """Returns a queued distribution per call — one scripted photo at a time."""

    model_id = "scripted-breed"

    def __init__(self, distributions: list[dict[int, float]]) -> None:
        self._queue = list(distributions)
        self.calls = 0

    def raw_probs(self, crop: Image.Image) -> dict[int, float]:
        self.calls += 1
        return self._queue.pop(0)


def build(breed: object, detector: object | None = None) -> RealPipeline:
    return RealPipeline(
        SETTINGS,
        detector or FakeDetector(),
        FakeEmbedder(),
        breed,  # type: ignore[arg-type]
        VectorIndex(_DIM),
        InMemoryAdminStore(),
    )


def test_one_photo_behaves_like_the_single_photo_estimate() -> None:
    pipeline = build(ScriptedBreed([{LABRADOR: 0.9, GOLDEN: 0.1}]))

    result = pipeline.breed_from_photos([sharp_jpeg()])

    assert result.photos_used == 1
    assert result.photos_rejected == 0
    assert result.breed is not None
    assert result.breed.top[0].label == "labrador-retriever"


def test_every_photo_is_classified_and_averaged() -> None:
    # Two photos disagree on which purebred; the shared mass decides. A vote
    # would have to break the tie arbitrarily — the average does not.
    scripted = ScriptedBreed(
        [
            {LABRADOR: 0.9, GOLDEN: 0.1},
            {LABRADOR: 0.3, GOLDEN: 0.7},
        ]
    )
    pipeline = build(scripted)

    result = pipeline.breed_from_photos([sharp_jpeg(1), sharp_jpeg(2)])

    assert scripted.calls == 2
    assert result.photos_used == 2
    assert result.breed is not None
    # mean(labrador) = 0.60, mean(golden) = 0.40 — labrador leads, but by the
    # averaged margin, not by the first photo's 0.9.
    assert result.breed.top[0].label == "labrador-retriever"
    assert result.breed.top[0].confidence == pytest.approx(0.60, abs=1e-3)
    assert result.breed.top[1].confidence == pytest.approx(0.40, abs=1e-3)


def test_one_confident_outlier_cannot_carry_the_estimate_alone() -> None:
    # The failure mode averaging exists to prevent: a single frame that is very
    # sure of the wrong thing, against three that agree on something else.
    scripted = ScriptedBreed(
        [
            {GOLDEN: 1.0},
            {LABRADOR: 0.8, GOLDEN: 0.2},
            {LABRADOR: 0.8, GOLDEN: 0.2},
            {LABRADOR: 0.8, GOLDEN: 0.2},
        ]
    )
    pipeline = build(scripted)

    result = pipeline.breed_from_photos([sharp_jpeg(i) for i in range(4)])

    assert result.breed is not None
    assert result.breed.top[0].label == "labrador-retriever"


def test_indie_heuristic_runs_on_the_average_not_per_photo() -> None:
    # The Indie problem in miniature. Each photo alone reads as a *confident*
    # purebred (0.95, well past both the flat and dominant thresholds) — so
    # per-photo, nothing ever looks indie, and a vote would just pick whichever
    # purebred appeared most often. But it is a **different** purebred each
    # time, which is what a dog with no class in the model actually looks like:
    # averaged, the distribution is flat, the flatness rule fires, and the
    # estimate says "indie/mix" instead of confidently naming a breed the dog
    # is not.
    scripted = ScriptedBreed(
        [
            {LABRADOR: 0.95, GOLDEN: 0.05},
            {GOLDEN: 0.95, BEAGLE: 0.05},
            {BEAGLE: 0.95, LABRADOR: 0.05},
        ]
    )
    pipeline = build(scripted)

    result = pipeline.breed_from_photos([sharp_jpeg(i) for i in range(3)])

    assert result.breed is not None
    assert result.breed.indie_or_mix is True
    assert result.breed.top[0].label == "indie"


def test_a_dog_that_reads_the_same_from_every_angle_stays_a_purebred() -> None:
    # The other side of the rule above: consistency across photos must not be
    # punished. A real Labrador photographed three times is still a Labrador,
    # and F-009 AC2 says so.
    scripted = ScriptedBreed([{LABRADOR: 0.9, GOLDEN: 0.1}] * 3)
    pipeline = build(scripted)

    result = pipeline.breed_from_photos([sharp_jpeg(i) for i in range(3)])

    assert result.breed is not None
    assert result.breed.indie_or_mix is False
    assert result.breed.top[0].label == "labrador-retriever"


def test_pariah_alike_mass_pooled_across_photos_still_reads_indie() -> None:
    # The other indie route: mass sitting on the dingo/basenji-family classes.
    # Individually each photo scatters it across different pariah-alikes; the
    # average pools it past the trigger threshold.
    scripted = ScriptedBreed(
        [
            {DINGO: 0.55, LABRADOR: 0.45},
            {BASENJI: 0.50, LABRADOR: 0.50},
            {DINGO: 0.45, LABRADOR: 0.55},
        ]
    )
    pipeline = build(scripted)

    result = pipeline.breed_from_photos([sharp_jpeg(i) for i in range(3)])

    assert result.breed is not None
    assert result.breed.indie_or_mix is True
    assert result.breed.top[0].label == "indie"


def test_a_rejected_photo_is_skipped_not_fatal() -> None:
    scripted = ScriptedBreed([{LABRADOR: 1.0}])
    pipeline = build(scripted)

    result = pipeline.breed_from_photos([b"not an image", sharp_jpeg()])

    assert result.photos_used == 1
    assert result.photos_rejected == 1
    assert scripted.calls == 1  # the unreadable photo never reached the model
    assert result.breed is not None
    assert result.breed.top[0].label == "labrador-retriever"


def test_all_photos_rejected_raises_the_gate_s_own_reason() -> None:
    # The app shows a targeted retake tip off this code, exactly as on a scan —
    # a silent empty estimate would tell the registrant nothing to act on.
    pipeline = build(ScriptedBreed([]), detector=BlindDetector())

    with pytest.raises((NoDogDetected, LowQuality)):
        pipeline.breed_from_photos([sharp_jpeg(1), sharp_jpeg(2)])


def test_no_photos_at_all_raises_rather_than_inventing_a_breed() -> None:
    pipeline = build(ScriptedBreed([]))

    with pytest.raises(NoDogDetected):
        pipeline.breed_from_photos([])


def test_every_emitted_label_is_in_the_display_space() -> None:
    # F-009 AC5 across the aggregation path too: no raw model label may leak.
    from app.pipeline.breed_labels import LABEL_SPACE

    pipeline = build(ScriptedBreed([{LABRADOR: 0.4, DINGO: 0.35, GOLDEN: 0.25}]))

    result = pipeline.breed_from_photos([sharp_jpeg()])

    assert result.breed is not None
    for guess in result.breed.top:
        assert guess.label in LABEL_SPACE
