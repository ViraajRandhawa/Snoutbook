"""Stage 2b — breed estimate (F-009).

A classifier gives raw dog-class probabilities; the mapping layer collapses them
to the curated display space and applies the Indie heuristic. Breed is an estimate
with two consumers (display fact + bounded soft signal) — never an identity gate.
It degrades gracefully: a failure here omits the breed block and the scan succeeds
(docs/03-ai/identification-pipeline.md#failure--edge-behavior-normative).

``estimate_breed`` is pure (no torch) so every heuristic rule is unit-testable
against a hand-built probability vector.
"""

from __future__ import annotations

from collections import defaultdict
from typing import TYPE_CHECKING, Protocol

from app.api.schemas import Breed, BreedLabel
from app.config import Settings
from app.pipeline.breed_labels import (
    DISPLAY_GROUP,
    DOG_CLASS_INDICES,
    INDIE_LABEL,
    INDIE_TRIGGER_INDICES,
    MIXED_LABEL,
    RAW_TO_DISPLAY,
)

if TYPE_CHECKING:
    from PIL.Image import Image


class BreedClassifier(Protocol):
    """Loads at startup; ``raw_probs`` maps a crop to {dog-class-index: prob}."""

    model_id: str

    def raw_probs(self, crop: Image) -> dict[int, float]: ...


class TimmImagenetBreed:
    """ImageNet backbone restricted to its dog classes — the zero-dependency
    fallback candidate (breed-imagenet-dogclasses-v1). Softmax over dog logits so a
    non-dog class can never surface (the gate has already ensured a dog)."""

    model_id = "breed-imagenet-dogclasses-v1"
    hf_model = "mobilenetv3_large_100.ra_in1k"

    def __init__(self) -> None:
        import timm  # heavy — deferred to startup
        import torch

        self._torch = torch
        model = timm.create_model(self.hf_model, pretrained=True)
        model.eval()
        self._model = model
        data_config = timm.data.resolve_model_data_config(model)
        self._transform = timm.data.create_transform(**data_config, is_training=False)
        self._dog_indices = list(DOG_CLASS_INDICES)

    def raw_probs(self, crop: Image) -> dict[int, float]:
        tensor = self._transform(crop.convert("RGB")).unsqueeze(0)
        with self._torch.inference_mode():
            logits = self._model(tensor)[0]
        dog_logits = logits[self._dog_indices]
        probs = self._torch.softmax(dog_logits, dim=0).cpu().tolist()
        return dict(zip(self._dog_indices, probs, strict=True))

    def probs_with_dog_mass(self, crop: Image) -> tuple[dict[int, float], float]:
        """``raw_probs`` plus the share of the *full* 1000-class softmax that
        lands on dog classes, from the same single forward pass (ADR-0025). It is
        how the service checks a box the phone drew without running its own
        detector: a crop of a cat, a wall or a person puts little mass on dogs."""
        tensor = self._transform(crop.convert("RGB")).unsqueeze(0)
        with self._torch.inference_mode():
            logits = self._model(tensor)[0]
        full = self._torch.softmax(logits, dim=0)
        dog_mass = float(full[self._dog_indices].sum().item())
        probs = self._torch.softmax(logits[self._dog_indices], dim=0).cpu().tolist()
        return dict(zip(self._dog_indices, probs, strict=True)), dog_mass


def probs_with_dog_mass(
    classifier: BreedClassifier, crop: Image
) -> tuple[dict[int, float], float | None]:
    """Dog-class probs and dog mass; mass is None for a classifier that can't
    tell (the caller then trusts its own detector instead)."""
    method = getattr(classifier, "probs_with_dog_mass", None)
    if method is None:
        return classifier.raw_probs(crop), None
    probs, mass = method(crop)
    return probs, float(mass)


def estimate_breed(raw_probs: dict[int, float], settings: Settings, model_id: str) -> Breed:
    """Map raw dog-class probs -> display top-3 + ``indieOrMix`` (pure).

    "indie" is promoted to top when the dingo/basenji-family mass is at least the
    threshold. "mixed" (shown as "Mixed / unsure") is promoted when there is no
    such mass but the distribution is flat (top-1 < threshold) or the top-3 spans
    >= N breed groups: the model not knowing is not a finding of Indie
    (docs/03-ai/breed-classification.md). Either sets ``indieOrMix``.
    """
    display: dict[str, float] = defaultdict(float)
    for idx, prob in raw_probs.items():
        display[RAW_TO_DISPLAY[idx]] += prob
    ranked = sorted(display.items(), key=lambda kv: kv[1], reverse=True)
    top1_conf = ranked[0][1] if ranked else 0.0

    indie_mass = sum(p for idx, p in raw_probs.items() if idx in INDIE_TRIGGER_INDICES)
    is_flat = top1_conf < settings.breed_flat_top1_threshold
    top3_groups = {DISPLAY_GROUP[label] for label, _ in ranked[: settings.breed_top_k]}
    # Spread only counts when no single breed dominates — a confident top-1 is
    # trusted as a purebred even if the tail sprinkles other groups.
    is_spread = (
        top1_conf < settings.breed_dominant_top1_threshold
        and len(top3_groups) >= settings.breed_group_spread_min
    )
    is_indie = indie_mass >= settings.breed_indie_mass_threshold
    indie_or_mix = is_indie or is_flat or is_spread

    top: list[BreedLabel] = []
    if indie_or_mix:
        # Confidence for the promoted label: the trigger mass, or how *un*confident
        # the top single breed is — whichever says it louder.
        open_conf = min(1.0, max(indie_mass, 1.0 - top1_conf) if is_indie else 1.0 - top1_conf)
        top.append(
            BreedLabel(
                label=INDIE_LABEL if is_indie else MIXED_LABEL, confidence=round(open_conf, 4)
            )
        )

    for label, conf in ranked:
        if is_indie and label == INDIE_LABEL:  # already promoted; never list twice
            continue
        top.append(BreedLabel(label=label, confidence=round(conf, 4)))
        if len(top) >= settings.breed_top_k:
            break

    return Breed(top=top[: settings.breed_top_k], indieOrMix=indie_or_mix, modelId=model_id)
