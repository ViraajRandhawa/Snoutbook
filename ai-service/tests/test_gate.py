"""Unit tests for the quality gate + primary-dog rule (F008-T6).

Threshold edges and each typed rejection, on synthesized images."""

from __future__ import annotations

import numpy as np
import pytest
from PIL import Image, ImageDraw, ImageFilter

from app.config import Settings
from app.errors import LowQuality, NoDogDetected
from app.pipeline.detection import RawDetection, select_primary
from app.pipeline.gate import gate


def _noisy(width: int = 200, height: int = 160) -> Image.Image:
    rng = np.random.default_rng(1)
    return Image.fromarray(rng.integers(0, 256, (height, width, 3), dtype=np.uint8))


def _flat(width: int = 200, height: int = 160) -> Image.Image:
    return Image.new("RGB", (width, height), color=(128, 128, 128))


def _natural(width: int = 200, height: int = 160) -> Image.Image:
    """Approximates real-photo statistics -- spatially correlated regions plus
    a few hard edges -- unlike i.i.d. noise, whose Laplacian variance is ~100x
    any real photo's and so can't catch a gate miscalibrated against it."""
    rng = np.random.default_rng(3)
    coarse = rng.integers(0, 256, (height // 8, width // 8, 3), dtype=np.uint8)
    base = Image.fromarray(coarse).resize((width, height), Image.BILINEAR)
    draw = ImageDraw.Draw(base)
    draw.rectangle((width // 4, height // 4, width // 2, height // 2), fill=(20, 20, 20))
    draw.ellipse((width // 2, height // 3, width - 10, height - 10), fill=(230, 230, 230))
    return base


SETTINGS = Settings()
BIG_BOX = RawDetection(bbox=(10, 10, 180, 140), confidence=0.9)  # ~0.79 of frame


def test_select_primary_prefers_confidence_times_area() -> None:
    small_sure = RawDetection(bbox=(0, 0, 10, 10), confidence=0.99)  # area 100
    big_unsure = RawDetection(bbox=(0, 0, 100, 100), confidence=0.6)  # area 10000
    assert select_primary([small_sure, big_unsure]) is big_unsure


def test_select_primary_empty_is_none() -> None:
    assert select_primary([]) is None


def test_gate_no_detection_raises_no_dog() -> None:
    with pytest.raises(NoDogDetected):
        gate(_noisy(), [], SETTINGS)


def test_gate_low_confidence_raises_no_dog() -> None:
    weak = RawDetection(bbox=(10, 10, 180, 140), confidence=0.3)
    with pytest.raises(NoDogDetected):
        gate(_noisy(), [weak], SETTINGS)


def test_gate_small_bbox_raises_too_small() -> None:
    tiny = RawDetection(bbox=(10, 10, 20, 20), confidence=0.9)  # ~0.0125 of frame
    with pytest.raises(LowQuality) as exc:
        gate(_noisy(), [tiny], SETTINGS)
    assert exc.value.reason == "too_small"


def test_gate_flat_image_raises_too_blurry() -> None:
    with pytest.raises(LowQuality) as exc:
        gate(_flat(), [BIG_BOX], SETTINGS)
    assert exc.value.reason == "too_blurry"


def test_gate_good_photo_returns_crop_and_quality() -> None:
    crop, quality, primary = gate(_noisy(), [BIG_BOX], SETTINGS)

    assert primary is BIG_BOX
    assert 0.0 <= quality.sharpness <= 1.0
    assert quality.bbox_area == pytest.approx(180 * 140 / (200 * 160), rel=1e-3)
    assert quality.dog_confidence == pytest.approx(0.9)
    assert crop.width > 0 and crop.height > 0


def test_gate_realistic_sharp_photo_passes() -> None:
    """Regression guard: the white-noise fixture's Laplacian variance is so far
    outside real-photo range that a miscalibrated full-scale constant could
    reject every real photo while this suite stayed green (it did -- see
    sharpness_var_full_scale's history in config.py). A photo-like image with
    real spatial correlation must pass."""
    crop, quality, _primary = gate(_natural(), [BIG_BOX], SETTINGS)
    assert quality.sharpness >= SETTINGS.gate_min_sharpness
    assert crop.width > 0 and crop.height > 0


def test_gate_realistic_blurred_photo_still_rejected() -> None:
    blurred = _natural().filter(ImageFilter.GaussianBlur(radius=6))
    with pytest.raises(LowQuality) as exc:
        gate(blurred, [BIG_BOX], SETTINGS)
    assert exc.value.reason == "too_blurry"


def test_gate_crop_clamps_to_image_bounds() -> None:
    # A bbox flush to the edge + 10% pad must not exceed the image.
    edge = RawDetection(bbox=(0, 0, 200, 160), confidence=0.9)
    crop, _quality, _primary = gate(_noisy(), [edge], SETTINGS)
    assert crop.width <= 200 and crop.height <= 160
