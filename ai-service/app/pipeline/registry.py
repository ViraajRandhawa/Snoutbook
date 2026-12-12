"""Model registry factory — maps ``ACTIVE_*`` config ids to implementations.

The registry ids here mirror docs/03-ai/model-registry.md. Adding a model is a
one-line entry plus its module; the bake-off decides which id goes into config.
Constructing a factory triggers the model's (heavy) load — done only at startup.
"""

from __future__ import annotations

from app.pipeline.breed import BreedClassifier, TimmImagenetBreed
from app.pipeline.detection import (
    CascadeDetector,
    Detector,
    FasterRcnnDetector,
    SsdliteDetector,
)
from app.pipeline.embedding import (
    Dinov2BaseV2Embedder,
    Dinov2Embedder,
    Dinov2V2Embedder,
    Embedder,
    MegaDescriptorEmbedder,
)

_DETECTORS: dict[str, type[Detector]] = {
    "ssdlite-mnv3-v1": SsdliteDetector,
    "fasterrcnn-mnv3-v1": FasterRcnnDetector,
    # The shipping detector: neither single model sees enough of the dogs this
    # product is for (see CascadeDetector's docstring). Loads both, runs the
    # second only when the first finds nothing.
    "cascade-ssdlite-frcnn-v1": CascadeDetector,
}
_EMBEDDERS: dict[str, type[Embedder]] = {
    "dinov2-s-v1": Dinov2Embedder,
    "dinov2-s-v2": Dinov2V2Embedder,
    "dinov2-b-v2": Dinov2BaseV2Embedder,
    # Evaluation-only (CC-BY-NC-4.0) — see the class docstring before activating.
    # CC-BY-NC-4.0 weights: offline bake-off only, never ACTIVE_EMBEDDER on a
    # deployed service (see MegaDescriptorEmbedder).
    "megadesc-t-v1": MegaDescriptorEmbedder,
}
_BREEDS: dict[str, type[BreedClassifier]] = {
    "breed-imagenet-dogclasses-v1": TimmImagenetBreed,
}


def _build(kind: str, model_id: str, table: dict[str, type]) -> object:
    try:
        return table[model_id]()
    except KeyError as exc:
        known = ", ".join(sorted(table)) or "none"
        raise ValueError(
            f"Unknown {kind} model id {model_id!r}. Set ACTIVE_{kind.upper()} to one of: {known}."
        ) from exc


def build_detector(model_id: str) -> Detector:
    return _build("detector", model_id, _DETECTORS)  # type: ignore[return-value]


def build_embedder(model_id: str) -> Embedder:
    return _build("embedder", model_id, _EMBEDDERS)  # type: ignore[return-value]


def build_breed(model_id: str) -> BreedClassifier:
    return _build("breed", model_id, _BREEDS)  # type: ignore[return-value]
