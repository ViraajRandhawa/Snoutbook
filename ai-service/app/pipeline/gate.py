"""Stage 1b — quality gate + crop (F-008).

Turns detections into a padded dog crop plus a ``Quality`` record, or a typed
rejection with a user-fixable reason. Everything downstream assumes a clean crop;
this stage makes that true or fails honestly
(docs/03-ai/identification-pipeline.md#stage-1--detection--quality-gate).
"""

from __future__ import annotations

from typing import TYPE_CHECKING

from app.api.schemas import Quality
from app.config import Settings
from app.errors import LowQuality, NoDogDetected
from app.pipeline.detection import RawDetection, select_primary

if TYPE_CHECKING:
    from PIL.Image import Image

    from app.pipeline.client_detection import ClientDetection


def _laplacian_variance(crop: Image) -> float:
    """Variance of a 3x3 discrete Laplacian over grayscale — a blur discriminator.

    Computed on the crop only (not the frame) so textured backgrounds can't rescue
    a blurry dog (F-008 risk mitigation). Pure numpy — no cv2 dependency.
    """
    import numpy as np

    gray = np.asarray(crop.convert("L"), dtype=np.float32)
    if gray.shape[0] < 3 or gray.shape[1] < 3:
        return 0.0
    lap = (
        -4.0 * gray[1:-1, 1:-1]
        + gray[:-2, 1:-1]
        + gray[2:, 1:-1]
        + gray[1:-1, :-2]
        + gray[1:-1, 2:]
    )
    return float(lap.var())


def _pad_and_crop(image: Image, bbox: tuple[float, float, float, float], pad: float) -> Image:
    """Crop the bbox with ``pad`` fraction of context, clamped to image bounds."""
    x, y, w, h = bbox
    dx, dy = w * pad, h * pad
    left = max(0, int(x - dx))
    top = max(0, int(y - dy))
    right = min(image.width, int(x + w + dx))
    bottom = min(image.height, int(y + h + dy))
    return image.crop((left, top, right, bottom))


def _squared_crop(image: Image, bbox: tuple[float, float, float, float], pad: float) -> Image:
    """The padded box grown to a square on its short side, using **real pixels**.

    The embedder needs a square input (docs/03-ai/embedding-and-search.md § the
    preprocessing contract). Squaring here rather than there means the extra area
    is genuine surrounding image wherever the frame allows it, instead of the flat
    bars the embedder would otherwise have to invent. Near a frame edge the box
    slides inward before it gives up and stays rectangular, so a dog photographed
    against the edge of the frame still yields the most context available.
    """
    x, y, w, h = bbox
    dx, dy = w * pad, h * pad
    left, top = x - dx, y - dy
    right, bottom = x + w + dx, y + h + dy

    side = max(right - left, bottom - top)
    side = min(side, float(image.width), float(image.height))
    cx, cy = (left + right) / 2.0, (top + bottom) / 2.0
    left, top = cx - side / 2.0, cy - side / 2.0
    # Slide the square back inside the frame before clamping, so the crop keeps
    # its full area instead of being trimmed against the edge it overhangs.
    left = min(max(0.0, left), image.width - side)
    top = min(max(0.0, top), image.height - side)
    return image.crop((int(left), int(top), int(left + side), int(top + side)))


def gate(
    image: Image, detections: list[RawDetection], settings: Settings
) -> tuple[Image, Quality, RawDetection]:
    """Apply the primary-dog rule + three gate checks. Returns (crop, quality, primary).

    ``primary`` carries the bbox for the response's detection block. Raises
    ``NoDogDetected`` (no confident dog) or ``LowQuality(reason)``
    (``too_small`` | ``too_blurry``). ``quality.sharpness`` is the Laplacian
    variance mapped to [0,1] via ``sharpness_var_full_scale``.

    Two crops exist for one reason each. Blur is judged on the **tight** padded
    box, so a busy background can't rescue a smeared dog (F-008's stated risk).
    The crop that leaves this function is the **square** one, because that is what
    the embedder consumes and squaring it here uses real pixels rather than
    invented bars (see ``_squared_crop``).
    """
    primary = select_primary(detections)
    if primary is None or primary.confidence < settings.gate_min_dog_confidence:
        raise NoDogDetected("We couldn't find a dog in this photo — get a bit closer?")

    frame_area = float(image.width * image.height)
    bbox_area = primary.area / frame_area if frame_area else 0.0
    if bbox_area < settings.gate_min_bbox_area:
        raise LowQuality("too_small", "The dog is too far away — move closer and retake.")

    tight = _pad_and_crop(image, primary.bbox, settings.crop_pad_fraction)
    sharpness = min(1.0, _laplacian_variance(tight) / settings.sharpness_var_full_scale)
    if sharpness < settings.gate_min_sharpness:
        raise LowQuality("too_blurry", "This photo is a little blurry — hold steady and retake.")

    quality = Quality(
        dogConfidence=round(primary.confidence, 4),
        bboxArea=round(bbox_area, 4),
        sharpness=round(sharpness, 4),
    )
    return _squared_crop(image, primary.bbox, settings.crop_pad_fraction), quality, primary


def gate_client_box(
    image: Image, client: ClientDetection, settings: Settings
) -> tuple[Image, Quality, RawDetection]:
    """``gate`` for a box the phone found (ADR-0025): same outputs, no detector.

    ``image`` is the phone's crop, so "too small" is judged from the share of the
    *original* photo the phone reports (``frame_area``); blur is measured here,
    on the tight padded box, exactly as ``gate`` does. Whether the box holds a
    dog at all is checked afterwards by the breed model's dog mass, and a caller
    falls back to ``gate`` on any rejection from here, so a phone can save the
    service work but never cause a wrong answer.
    """
    if client.frame_area < settings.gate_min_bbox_area:
        raise LowQuality("too_small", "The dog is too far away — move closer and retake.")
    x, y, w, h = client.bbox
    bbox = (x * image.width, y * image.height, w * image.width, h * image.height)
    primary = RawDetection(bbox=bbox, confidence=client.confidence)

    tight = _pad_and_crop(image, bbox, settings.crop_pad_fraction)
    sharpness = min(1.0, _laplacian_variance(tight) / settings.sharpness_var_full_scale)
    if sharpness < settings.gate_min_sharpness:
        raise LowQuality("too_blurry", "This photo is a little blurry — hold steady and retake.")

    quality = Quality(
        dogConfidence=round(client.confidence, 4),
        bboxArea=round(client.frame_area, 4),
        sharpness=round(sharpness, 4),
    )
    return _squared_crop(image, bbox, settings.crop_pad_fraction), quality, primary
