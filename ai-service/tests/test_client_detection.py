"""ADR-0025: a scan may carry the phone's own dog box (``clientDetection``).

The service skips its detector only when that box passes the gate *and* the
breed model puts enough of its full softmax on dog classes; every doubt falls
back to the detector, so a phone can save work but never cause a wrong answer.
"""

from __future__ import annotations

import json
from io import BytesIO

import numpy as np
import pytest
from PIL import Image

from app.admin.store import InMemoryAdminStore
from app.config import Settings
from app.errors import LowQuality, NoDogDetected
from app.pipeline.client_detection import ClientDetection, parse_client_detection
from app.pipeline.detection import RawDetection
from app.pipeline.gate import gate_client_box
from app.pipeline.real import RealPipeline
from app.search.index import VectorIndex
from tests.conftest import build_client
from tests.test_pipeline_integration import _DIM, FakeEmbedder

SETTINGS = Settings()


def _noise(width: int = 240, height: int = 240) -> Image.Image:
    rng = np.random.default_rng(7)
    return Image.fromarray(rng.integers(0, 255, (height, width, 3), dtype=np.uint8))


def _flat(width: int = 240, height: int = 240) -> Image.Image:
    return Image.new("RGB", (width, height), (120, 110, 100))


def _jpeg(image: Image.Image) -> bytes:
    buffer = BytesIO()
    image.save(buffer, format="JPEG", quality=95)
    return buffer.getvalue()


def _client(**overrides: object) -> ClientDetection:
    fields: dict[str, object] = {
        "source": "apple-vision",
        "confidence": 0.8,
        "bbox": (0.2, 0.2, 0.6, 0.6),
        "frame_area": 0.3,
    }
    fields.update(overrides)
    return ClientDetection(**fields)  # type: ignore[arg-type]


# --- the form field ------------------------------------------------------------


def test_parses_the_documented_shape() -> None:
    raw = json.dumps(
        {
            "source": "apple-vision",
            "confidence": 0.9,
            "bbox": [0.1, 0.2, 0.5, 0.6],
            "frameArea": 0.4,
        }
    )
    assert parse_client_detection(raw) == ClientDetection(
        "apple-vision", 0.9, (0.1, 0.2, 0.5, 0.6), 0.4
    )


@pytest.mark.parametrize(
    "raw",
    [
        None,
        "",
        "not json",
        "[1, 2]",
        json.dumps({"confidence": 0.9, "bbox": [0, 0, 1, 1], "frameArea": 0.4}),
        json.dumps({"source": "x", "confidence": 1.5, "bbox": [0, 0, 1, 1], "frameArea": 0.4}),
        json.dumps({"source": "x", "confidence": True, "bbox": [0, 0, 1, 1], "frameArea": 0.4}),
        json.dumps({"source": "x", "confidence": 0.9, "bbox": [0, 0, 1], "frameArea": 0.4}),
        json.dumps({"source": "x", "confidence": 0.9, "bbox": [0.5, 0, 0.6, 1], "frameArea": 0.4}),
        json.dumps({"source": "x", "confidence": 0.9, "bbox": [0, 0, 0, 1], "frameArea": 0.4}),
        json.dumps({"source": "x", "confidence": 0.9, "bbox": [0, 0, "1", 1], "frameArea": 0.4}),
        '{"source": "x", "confidence": NaN, "bbox": [0, 0, 1, 1], "frameArea": 0.4}',
        json.dumps({"source": "x" * 2000}),
    ],
)
def test_anything_malformed_is_absent(raw: str | None) -> None:
    assert parse_client_detection(raw) is None


# --- the gate on a phone's box -----------------------------------------------------


def test_client_gate_scales_the_box_and_reports_the_phone_numbers() -> None:
    crop, quality, primary = gate_client_box(_noise(), _client(), SETTINGS)
    assert primary.bbox == pytest.approx((48.0, 48.0, 144.0, 144.0))
    assert quality.dog_confidence == 0.8
    assert quality.bbox_area == 0.3  # the original photo's share, not the crop's
    assert quality.sharpness == 1.0
    assert crop.width == crop.height


def test_client_gate_too_small_comes_from_frame_area() -> None:
    with pytest.raises(LowQuality) as rejection:
        gate_client_box(_noise(), _client(frame_area=SETTINGS.gate_min_bbox_area - 0.01), SETTINGS)
    assert rejection.value.reason == "too_small"


def test_client_gate_recomputes_blur_itself() -> None:
    with pytest.raises(LowQuality) as rejection:
        gate_client_box(_flat(), _client(), SETTINGS)
    assert rejection.value.reason == "too_blurry"


# --- the pipeline ------------------------------------------------------------------


class CountingDetector:
    model_id = "counting-detector"

    def __init__(self, found: bool = True) -> None:
        self.calls = 0
        self.found = found

    def detect(self, image: Image.Image) -> list[RawDetection]:
        self.calls += 1
        if not self.found:
            return []
        return [RawDetection(bbox=(0, 0, image.width, image.height), confidence=0.99)]


class MassBreed:
    """Breed fake that also reports dog mass (``None`` = a classifier that can't)."""

    model_id = "mass-breed"

    def __init__(self, mass: float | None) -> None:
        self.mass = mass

    def raw_probs(self, crop: Image.Image) -> dict[int, float]:
        return {208: 1.0}

    def probs_with_dog_mass(self, crop: Image.Image) -> tuple[dict[int, float], float]:
        return {208: 1.0}, self.mass


class NoMassBreed:
    model_id = "no-mass-breed"

    def raw_probs(self, crop: Image.Image) -> dict[int, float]:
        return {208: 1.0}


def _pipeline(
    breed: object, *, detector: CountingDetector | None = None, settings: Settings = SETTINGS
) -> tuple[RealPipeline, CountingDetector]:
    detector = detector or CountingDetector()
    pipeline = RealPipeline(
        settings,
        detector,
        FakeEmbedder(),
        breed,
        VectorIndex(_DIM),
        InMemoryAdminStore(),  # type: ignore[arg-type]
    )
    return pipeline, detector


def test_an_accepted_phone_box_skips_the_detector() -> None:
    pipeline, detector = _pipeline(MassBreed(0.95))
    result = pipeline.analyze(_jpeg(_noise()), None, _client())
    assert detector.calls == 0
    assert result.detection.source == "client"
    assert result.detection.quality is not None
    assert result.detection.quality.bbox_area == 0.3
    assert result.breed is not None  # the checking pass doubles as the breed stage


def test_no_client_box_is_the_old_path() -> None:
    pipeline, detector = _pipeline(MassBreed(0.95))
    result = pipeline.analyze(_jpeg(_noise()), None)
    assert detector.calls == 1
    assert result.detection.source == "server"


@pytest.mark.parametrize(
    ("breed", "client"),
    [
        (MassBreed(0.2), _client()),  # the box holds no dog by the breed model's reckoning
        (NoMassBreed(), _client()),  # a classifier that can't tell
        (MassBreed(0.95), _client(frame_area=0.01)),  # phone says too small: look again
    ],
)
def test_any_doubt_falls_back_to_the_detector(breed: object, client: ClientDetection) -> None:
    pipeline, detector = _pipeline(breed)
    result = pipeline.analyze(_jpeg(_noise()), None, client)
    assert detector.calls == 1
    assert result.detection.source == "server"


def test_a_blurry_phone_box_still_gets_the_servers_own_verdict() -> None:
    pipeline, detector = _pipeline(MassBreed(0.95))
    with pytest.raises(LowQuality) as rejection:
        pipeline.analyze(_jpeg(_flat()), None, _client())
    assert detector.calls == 1
    assert rejection.value.reason == "too_blurry"


def test_a_phone_box_never_overrules_a_detector_that_finds_no_dog() -> None:
    pipeline, _ = _pipeline(MassBreed(0.2), detector=CountingDetector(found=False))
    with pytest.raises(NoDogDetected):
        pipeline.analyze(_jpeg(_noise()), None, _client())


def test_the_kill_switch_ignores_the_phone() -> None:
    pipeline, detector = _pipeline(MassBreed(0.95), settings=Settings(trust_client_detection=False))
    result = pipeline.analyze(_jpeg(_noise()), None, _client())
    assert detector.calls == 1
    assert result.detection.source == "server"


# --- the endpoint --------------------------------------------------------------------


@pytest.mark.parametrize("field", ['{"source":"apple-vision"}', "garbage"])
def test_analyze_accepts_the_field_and_never_400s_on_it(field: str) -> None:
    response = build_client().post(
        "/v1/analyze",
        files={"image": ("dog.jpg", _jpeg(_noise()), "image/jpeg")},
        data={"clientDetection": field},
    )
    assert response.status_code == 200
