"""Stage 1a — dog detection (F-008).

A detector maps a full image to zero-or-more dog boxes with confidences; the
primary-dog rule picks one. COCO-pretrained torchvision detectors only (permissive
license — YOLO's AGPL is excluded, R-005). Model choice is config
(``ACTIVE_DETECTOR``); the bake-off picks the winner (F008-T5).
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import TYPE_CHECKING, Protocol

if TYPE_CHECKING:
    from collections.abc import Callable

    from PIL.Image import Image
    from torch import Tensor, nn

    _Built = tuple[nn.Module, Callable[[Image], Tensor], int]


@dataclass(frozen=True)
class RawDetection:
    """One detected dog. ``bbox`` is (x, y, w, h) in pixels of the source image."""

    bbox: tuple[float, float, float, float]
    confidence: float

    @property
    def area(self) -> float:
        return self.bbox[2] * self.bbox[3]


class Detector(Protocol):
    """Loads at startup; ``detect`` runs per image. ``model_id`` is a registry id."""

    model_id: str

    def detect(self, image: Image) -> list[RawDetection]: ...


def select_primary(detections: list[RawDetection]) -> RawDetection | None:
    """Primary-dog rule: highest ``confidence x bbox_area`` (pipeline stage 1).

    One scan identifies one dog (Known Limitations). Returns None for an empty
    list — the caller maps that to NO_DOG_DETECTED after the confidence gate.
    """
    return max(detections, key=lambda d: d.confidence * d.area, default=None)


class _TorchvisionDetector:
    """Shared base for torchvision COCO detectors: run model, keep the dog class."""

    model_id = "torchvision-detector"

    def __init__(self) -> None:
        import torch  # heavy — deferred to startup, never import time

        self._torch = torch
        self._model, self._preprocess, self._dog_label = self._build()
        self._model.eval()

    def _build(self) -> _Built:
        raise NotImplementedError

    def detect(self, image: Image) -> list[RawDetection]:
        rgb = image.convert("RGB")
        tensor = self._preprocess(rgb)
        with self._torch.inference_mode():
            output = self._model([tensor])[0]
        boxes = output["boxes"].tolist()
        labels = output["labels"].tolist()
        scores = output["scores"].tolist()
        detections: list[RawDetection] = []
        for (x1, y1, x2, y2), label, score in zip(boxes, labels, scores, strict=True):
            if label != self._dog_label:
                continue
            detections.append(
                RawDetection(bbox=(x1, y1, x2 - x1, y2 - y1), confidence=float(score))
            )
        return detections


class SsdliteDetector(_TorchvisionDetector):
    """SSDLite320-MobileNetV3 (COCO). Primary detector candidate — fast on CPU."""

    model_id = "ssdlite-mnv3-v1"

    def _build(self) -> _Built:
        from torchvision.models.detection import (
            SSDLite320_MobileNet_V3_Large_Weights as W,
        )
        from torchvision.models.detection import ssdlite320_mobilenet_v3_large

        weights = W.DEFAULT
        model = ssdlite320_mobilenet_v3_large(weights=weights)
        dog_label = weights.meta["categories"].index("dog")
        return model, weights.transforms(), dog_label


class CascadeDetector:
    """SSDLite first; FasterRCNN only when SSDLite finds nothing that clears the gate.

    Neither detector is better than the other — they are better at *different
    photographs*, and the union is what the product needs (BUG-027, BUG-029,
    BUG-031; numbers in model-registry.md):

    * SSDLite alone is **blind to black-coated dogs** — 0 detections across 32
      photographs of three black dogs, and it rejected 75% of a held-out set.
    * FasterRCNN fixes that, but **regresses on resting dogs on sand**: a large,
      sharp, well-lit Indian Pariah dog asleep in the sun went 0.983 → 0.064.
      That is the target population in its most characteristic pose, so it is
      not an acceptable trade to simply accept.
    * On a resting-dog set the two each passed 5 of 10 — but not the same 5.
      Taking whichever one sees a dog passes 6, and over the whole 126-photo
      set 103 of 124 against 74 (SSDLite) and 99 (FasterRCNN). Four resting
      photos still fail both, so this reduces BUG-027 rather than closing it.

    **Cascade rather than ensemble, so the cost is paid only where it buys
    something.** The fallback runs only when the primary produced nothing above
    ``gate_min_dog_confidence`` — i.e. only on photos that were about to be
    rejected anyway. The common path costs exactly what SSDLite always cost;
    the ~+480 ms second pass lands on the photos that would otherwise have been
    a "No dog found" screen, which is the one place it is clearly worth it.

    Reads the gate threshold from settings rather than hardcoding 0.5: this
    class's whole job is to predict what the gate will do, so the two must not
    be able to drift apart.
    """

    model_id = "cascade-ssdlite-frcnn-v1"

    def __init__(
        self,
        primary: Detector | None = None,
        fallback: Detector | None = None,
        min_confidence: float | None = None,
    ) -> None:
        # The arguments exist so the selection logic is testable without loading
        # two real models; production always constructs it bare, from the registry.
        from app.config import get_settings

        self._primary = primary if primary is not None else SsdliteDetector()
        self._fallback = fallback if fallback is not None else FasterRcnnDetector()
        self._min_confidence = (
            min_confidence if min_confidence is not None else get_settings().gate_min_dog_confidence
        )

    def detect(self, image: Image) -> list[RawDetection]:
        primary = self._primary.detect(image)
        best = select_primary(primary)
        if best is not None and best.confidence >= self._min_confidence:
            return primary

        fallback = self._fallback.detect(image)
        challenger = select_primary(fallback)
        if challenger is None:
            return primary
        if best is None or challenger.confidence > best.confidence:
            return fallback
        return primary


class FasterRcnnDetector(_TorchvisionDetector):
    """FasterRCNN-MobileNetV3-320 (COCO). Fallback if SSDLite recall disappoints."""

    model_id = "fasterrcnn-mnv3-v1"

    def _build(self) -> _Built:
        from torchvision.models.detection import (
            FasterRCNN_MobileNet_V3_Large_320_FPN_Weights as W,
        )
        from torchvision.models.detection import fasterrcnn_mobilenet_v3_large_320_fpn

        weights = W.DEFAULT
        model = fasterrcnn_mobilenet_v3_large_320_fpn(weights=weights)
        dog_label = weights.meta["categories"].index("dog")
        return model, weights.transforms(), dog_label
