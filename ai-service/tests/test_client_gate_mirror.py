"""The app judges "too small" and "too blurry" on the phone with copies of the
gate's thresholds (ADR-0025, app/lib/core/images/dog_vision.dart). If the two
drift apart, the phone turns away photos the service would accept, or uploads
photos it will reject. This fails first."""

from __future__ import annotations

import re
from pathlib import Path

import pytest

from app.config import Settings

_DART = Path(__file__).resolve().parents[2] / "app/lib/core/images/dog_vision.dart"

_PAIRS = {
    "kGateMinBboxArea": "gate_min_bbox_area",
    "kCropPadFraction": "crop_pad_fraction",
    "kSharpnessVarFullScale": "sharpness_var_full_scale",
    "kGateMinSharpness": "gate_min_sharpness",
}


@pytest.mark.skipif(not _DART.exists(), reason="app/ is not next to ai-service/ (container build)")
@pytest.mark.parametrize(("dart_name", "setting"), sorted(_PAIRS.items()))
def test_app_copy_matches_the_gate(dart_name: str, setting: str) -> None:
    match = re.search(rf"const double {dart_name} = ([0-9.]+);", _DART.read_text())
    assert match, f"{dart_name} not found in {_DART}"
    assert float(match.group(1)) == getattr(Settings(), setting)
