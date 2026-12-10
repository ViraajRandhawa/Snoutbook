"""The explicit-photo filter (ADR-0052): one score per image, P(NSFW) in 0..1.

Every dog photo, and every hero or map thumbnail the app makes from one, goes
through it before it is stored (``app/api/photos.py``). It sits beside the dog
gate on berry: CPU only, offline, weights baked into the image and pinned.

Model: Marqo/nsfw-image-detection-384 (Apache-2.0), a timm ``vit_tiny_patch16_384``
fine-tuned NSFW/SFW, 5.7M parameters. Measured on berry (Pi 4, fp32, 4 threads,
resize included): median 0.73 s, p95 1.3 s, +86 MB resident. int8 dynamic
quantisation was slower on the Pi and moved scores by up to 0.07, so fp32.

Thresholds (Settings ``nsfw_hold_at`` / ``nsfw_reject_at``): the model's own
published eval puts NSFW recall near 0.99 at 0.2-0.25 and precision near 0.99 at
0.8+; on 121 hard SFW dog photos (pariahs, puppies, hairless breeds, beaches,
baths, people holding dogs) the highest score was 0.17. So a score from 0.25 is
held for a person to look at, and from 0.85 refused outright.
"""

from __future__ import annotations

import hashlib
from typing import TYPE_CHECKING, Literal, Protocol

if TYPE_CHECKING:
    from PIL.Image import Image

Verdict = Literal["ok", "held", "rejected"]


class NsfwClassifier(Protocol):
    model_id: str

    def scores(self, images: list[Image]) -> list[float]:
        """P(NSFW) for each image, in order."""
        ...


def verdict(score: float, hold_at: float, reject_at: float) -> Verdict:
    if score >= reject_at:
        return "rejected"
    if score >= hold_at:
        return "held"
    return "ok"


class MarqoNsfw384:
    model_id = "nsfw-marqo-vit-tiny-384-v1"
    repo = "Marqo/nsfw-image-detection-384"
    revision = "0c26ec22111b83f106d72a55f611ec35962bcb65"
    sha256 = "6bf2e0f64a1d20169736c2836e3a787b12379fdc08ba87f7d94a7a3d58eeefce"

    def __init__(self) -> None:
        import timm  # heavy — deferred to startup
        import torch
        from huggingface_hub import hf_hub_download

        # The weights must be exactly the ones measured: a moved tag or a
        # tampered cache is a refusal to start, not a different filter.
        path = hf_hub_download(self.repo, "model.safetensors", revision=self.revision)
        digest = hashlib.sha256()
        with open(path, "rb") as f:
            for block in iter(lambda: f.read(1 << 20), b""):
                digest.update(block)
        if digest.hexdigest() != self.sha256:
            raise RuntimeError(f"{self.repo} weights do not match the pinned sha256")
        self._torch = torch
        model = timm.create_model(f"hf_hub:{self.repo}@{self.revision}", pretrained=True)
        model.eval()
        self._model = model
        config = timm.data.resolve_model_data_config(model)
        self._transform = timm.data.create_transform(**config, is_training=False)
        labels = model.pretrained_cfg.get("label_names") or ["NSFW", "SFW"]
        self._nsfw = list(labels).index("NSFW")

    def scores(self, images: list[Image]) -> list[float]:
        if not images:
            return []
        batch = self._torch.stack([self._transform(i.convert("RGB")) for i in images])
        with self._torch.inference_mode():
            probs = self._torch.softmax(self._model(batch), dim=1)
        return [float(p[self._nsfw].item()) for p in probs]


class StubNsfw:
    """Torch-free stand-in for tests: the mean colour decides. Mostly red reads as
    explicit (0.97), mostly yellow as borderline (0.5), anything else as 0.01."""

    model_id = "nsfw-stub"

    def scores(self, images: list[Image]) -> list[float]:
        out = []
        for image in images:
            r, g, b = image.convert("RGB").resize((1, 1)).getpixel((0, 0))  # type: ignore[misc]
            if r > 180 and g < 80 and b < 80:
                out.append(0.97)
            elif r > 180 and g > 180 and b < 80:
                out.append(0.5)
            else:
                out.append(0.01)
        return out


_NSFW: dict[str, type] = {MarqoNsfw384.model_id: MarqoNsfw384, StubNsfw.model_id: StubNsfw}


def build_nsfw(model_id: str) -> NsfwClassifier | None:
    """None for "none": photo uploads then answer 503 (fail closed)."""
    if model_id == "none":
        return None
    try:
        return _NSFW[model_id]()
    except KeyError as exc:
        raise ValueError(
            f"Unknown nsfw model id {model_id!r}. Set ACTIVE_NSFW to one of: {', '.join(_NSFW)}."
        ) from exc
