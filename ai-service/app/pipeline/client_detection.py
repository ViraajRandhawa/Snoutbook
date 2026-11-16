"""The phone's own dog detection, sent with a scan (ADR-0025).

An iOS client that found the dog with Apple Vision uploads a square crop around
it plus an optional ``clientDetection`` form field: JSON
``{"source": str, "confidence": 0..1, "bbox": [x, y, w, h], "frameArea": 0..1}``,
``bbox`` as fractions of the **uploaded** image (top-left origin) and
``frameArea`` the box's share of the original photo, which the crop no longer
shows. Anything malformed is ignored, never a 400: the scan simply runs the
server detector as it always has.

Scans only. ``/v1/index`` writes the identity corpus and always runs the server
detector, so a client box can never put a non-dog into the gallery.
"""

from __future__ import annotations

import json
import logging
import math
from dataclasses import dataclass

logger = logging.getLogger("pawid")

_MAX_FIELD_CHARS = 1024
_EPS = 1e-6


@dataclass(frozen=True)
class ClientDetection:
    source: str
    confidence: float
    bbox: tuple[float, float, float, float]  # fractions of the uploaded image
    frame_area: float  # fraction of the original photo


def _unit(value: object) -> float | None:
    """A finite number in [0, 1], else None (bools are not numbers here)."""
    if isinstance(value, bool) or not isinstance(value, int | float):
        return None
    number = float(value)
    if not math.isfinite(number) or number < 0.0 or number > 1.0:
        return None
    return number


def parse_client_detection(raw: str | None) -> ClientDetection | None:
    """The field as sent, or None when absent or not exactly the documented shape."""
    if raw is None or raw == "":
        return None
    detection = _parse(raw)
    if detection is None:
        logger.info("ignored malformed clientDetection field")
    return detection


def _parse(raw: str) -> ClientDetection | None:
    if len(raw) > _MAX_FIELD_CHARS:
        return None
    try:
        data = json.loads(raw)
    except ValueError:
        return None
    if not isinstance(data, dict):
        return None

    source = data.get("source")
    if not isinstance(source, str) or not 0 < len(source) <= 32:
        return None
    confidence = _unit(data.get("confidence"))
    frame_area = _unit(data.get("frameArea"))
    bbox = data.get("bbox")
    if confidence is None or frame_area is None or not isinstance(bbox, list) or len(bbox) != 4:
        return None
    parts = [_unit(v) for v in bbox]
    if any(p is None for p in parts):
        return None
    x, y, w, h = (float(p) for p in parts if p is not None)
    if w <= 0.0 or h <= 0.0 or x + w > 1.0 + _EPS or y + h > 1.0 + _EPS:
        return None
    return ClientDetection(
        source=source, confidence=confidence, bbox=(x, y, w, h), frame_area=frame_area
    )
