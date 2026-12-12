"""Stage 2 — visual identity embedding (F-010).

One embedder maps a dog crop to an L2-normalized vector; cosine similarity in that
space approximates identity. Candidates sit behind one interface and are chosen by
config (``ACTIVE_EMBEDDER``); the M2 bake-off on ``field-v1`` picks the winner and
answers VQ1 — the make-or-break question (docs/03-ai/embedding-and-search.md).

Preprocessing is part of the model identity: any change is a new ``embeddingModelId``
because it changes the geometry — which is why the ``-v2`` ids below exist rather
than the ``-v1`` ones being edited in place.

**Why v1 was replaced (2026-07-26).** v1 fed the detector crop straight into timm's
canonical eval transform, which is ``Resize(short side) -> CenterCrop(square)``. For
DINOv2 that meant a 518x518 center crop of an arbitrarily-shaped dog box: on a lying
dog (wide box) the transform threw away the head and tail and embedded the torso; on
a standing dog (tall box) it kept the chest. *Which part of the dog got embedded
therefore depended on the dog's pose*, so two photos of one dog described two
different pieces of it and their cosine collapsed. Same-image scans still matched
perfectly (identical bytes -> identical discard), which is exactly the reported
symptom: self-match works, a second photo does not.

v2 fixes the geometry (whole dog, always, aspect preserved), adds the patch-token
half of the descriptor, and averages over a horizontal flip. Measured on real
photos in docs/03-ai/model-registry.md.
"""

from __future__ import annotations

from typing import TYPE_CHECKING, Protocol

if TYPE_CHECKING:
    from types import ModuleType

    import numpy as np
    from PIL.Image import Image
    from torch import Tensor

    class _Backbone(Protocol):
        """What this module needs from a timm backbone — declared rather than
        typed as ``Any`` so a model that can't supply it fails type-checking
        instead of at the first request in production."""

        num_features: int

        def eval(self) -> _Backbone: ...

        def forward_features(self, x: Tensor) -> Tensor: ...

        def __call__(self, x: Tensor) -> Tensor: ...


class Embedder(Protocol):
    """Loads at startup; ``embed`` runs per crop. ``dim`` = output dimensionality."""

    model_id: str
    dim: int

    def embed(self, crop: Image) -> np.ndarray: ...


def letterbox(crop: Image, size: int) -> Image:
    """Fit ``crop`` into a ``size`` x ``size`` square **without changing its aspect
    ratio and without discarding any of it**.

    The whole dog reaches the backbone no matter how the box is shaped, so the
    descriptor describes the same animal from every pose. Residual bars are filled
    with the crop's own mean colour rather than black: a flat fill in the image's
    own palette adds the least spurious edge energy, and the gate already hands us
    a near-square box so the bars are usually thin.
    """
    from PIL import Image as PILImage
    from PIL import ImageOps

    rgb = crop.convert("RGB")
    mean_color = rgb.resize((1, 1), PILImage.Resampling.BILINEAR).getpixel((0, 0))
    fill = tuple(mean_color) if isinstance(mean_color, tuple) else (128, 128, 128)
    return ImageOps.pad(rgb, (size, size), method=PILImage.Resampling.BICUBIC, color=fill)


class _TimmEmbedder:
    """Shared timm backbone embedder: features head off, L2-normalized output.

    Subclasses set ``hf_model`` / ``model_id`` and may override the knobs below.
    """

    hf_model = ""
    model_id = "timm-embedder"

    #: Square side fed to the backbone. Kept small deliberately — DINOv2's native
    #: 518 costs ~5x the CPU of 224 for no measured identity gain here, and that
    #: budget buys the flip pass instead (docs/03-ai/embedding-and-search.md).
    input_size = 224
    #: Concatenate mean-pooled patch tokens onto the CLS token. CLS carries "what
    #: kind of thing is this", patch-mean carries "what does this particular
    #: surface look like" — coat pattern, markings — which is the identity signal.
    use_patch_tokens = True
    #: Average the descriptor over the crop and its mirror. A dog photographed
    #: from its left and its right are near-mirror views of one animal; averaging
    #: makes the descriptor side-agnostic for the cost of one extra forward pass.
    flip_tta = True

    def __init__(self) -> None:
        import timm  # heavy — deferred to startup
        import torch

        self._torch = torch
        model = self._create(timm)
        model.eval()
        self._model = model
        self._prefix_tokens = int(getattr(model, "num_prefix_tokens", 1))

        data_config = timm.data.resolve_model_data_config(model)
        self._mean = data_config["mean"]
        self._std = data_config["std"]

        # Read the true feature width rather than assuming it — keeps the vector
        # contract honest if a candidate's backbone differs.
        width = int(model.num_features)
        self.dim = width * 2 if self.use_patch_tokens else width

    def _create(self, timm: ModuleType) -> _Backbone:
        """Build the backbone at ``input_size``.

        ViTs accept ``img_size`` and resample their position embeddings to match;
        anything that doesn't is built at its native size and simply sees a
        letterboxed square, which is still the geometry fix that matters.
        """
        try:
            return timm.create_model(
                self.hf_model, pretrained=True, num_classes=0, img_size=self.input_size
            )
        except TypeError:
            return timm.create_model(self.hf_model, pretrained=True, num_classes=0)

    def _to_tensor(self, square: Image) -> Tensor:
        import numpy as np

        array = np.asarray(square, dtype="float32") / 255.0
        tensor = self._torch.from_numpy(array).permute(2, 0, 1)
        mean = self._torch.tensor(self._mean).view(3, 1, 1)
        std = self._torch.tensor(self._std).view(3, 1, 1)
        return ((tensor - mean) / std).unsqueeze(0)

    def _descriptor(self, batch: Tensor) -> Tensor:
        """CLS (+ mean patch token) descriptor for a preprocessed batch."""
        functional = self._torch.nn.functional
        features = self._model.forward_features(batch)
        if features.ndim != 3:  # pooled-only backbone (CNNs): use it as-is
            return functional.normalize(features.flatten(1), dim=1)

        cls = features[:, 0]
        if not self.use_patch_tokens:
            return functional.normalize(cls, dim=1)
        patches = features[:, self._prefix_tokens :].mean(dim=1)
        # Normalize each half before concatenating so neither half's raw scale
        # decides how much it counts — they contribute equally by construction.
        return functional.normalize(
            self._torch.cat(
                [functional.normalize(cls, dim=1), functional.normalize(patches, dim=1)],
                dim=1,
            ),
            dim=1,
        )

    def embed(self, crop: Image) -> np.ndarray:
        from PIL import ImageOps

        square = letterbox(crop, self.input_size)
        views = [square, ImageOps.mirror(square)] if self.flip_tta else [square]

        with self._torch.inference_mode():
            # Both views in one forward pass: the same vector as two passes (cosine
            # 1.0 measured on berry, ADR-0034) for less time on a Pi's four cores.
            batch = self._torch.cat([self._to_tensor(view) for view in views])
            descriptors = self._descriptor(batch)  # one normalized row per view
            pooled = descriptors.mean(dim=0, keepdim=True)
            pooled = self._torch.nn.functional.normalize(pooled, dim=1)
        return pooled[0].cpu().numpy().astype("float32")


class Dinov2Embedder(_TimmEmbedder):
    """DINOv2 ViT-S/14 (Meta, Apache-2.0) — the v1 wiring, kept for reproducibility.

    Native 518px, timm's center-cropping transform, CLS only, no flip. Its numbers
    are in the Model Registry; it is not the shipped embedder (see ``-v2``).
    """

    hf_model = "vit_small_patch14_dinov2.lvd142m"
    model_id = "dinov2-s-v1"
    input_size = 518
    use_patch_tokens = False
    flip_tta = False

    def _create(self, timm: ModuleType) -> _Backbone:  # v1 built at native size
        return timm.create_model(self.hf_model, pretrained=True, num_classes=0)

    def embed(self, crop: Image) -> np.ndarray:
        """v1's exact preprocessing — timm's canonical transform, warts included."""
        import numpy as np
        import timm

        if not hasattr(self, "_v1_transform"):
            config = timm.data.resolve_model_data_config(self._model)
            self._v1_transform = timm.data.create_transform(**config, is_training=False)
        tensor = self._v1_transform(crop.convert("RGB")).unsqueeze(0)
        with self._torch.inference_mode():
            features = self._model(tensor)
        vector = features[0].cpu().numpy().astype("float32")
        norm = float(np.linalg.norm(vector))
        return vector / norm if norm > 0.0 else vector


class Dinov2V2Embedder(_TimmEmbedder):
    """DINOv2 ViT-S/14 at 224, letterboxed, CLS+patch-mean, flip-averaged — **the
    shipped embedder**. 768-d, Apache-2.0, ~5x faster than v1 despite the flip pass."""

    hf_model = "vit_small_patch14_dinov2.lvd142m"
    model_id = "dinov2-s-v2"


class Dinov2BaseV2Embedder(_TimmEmbedder):
    """DINOv2 ViT-B/14 with registers, same v2 preprocessing — 1536-d, ~4x the CPU
    of the small variant. The upgrade path if ViT-S stops separating dogs as the
    gallery grows; over the 1024-float dimensionality target, so adopting it is a
    Data Model decision, not a config flip."""

    hf_model = "vit_base_patch14_reg4_dinov2.lvd142m"
    model_id = "dinov2-b-v2"


class MegaDescriptorEmbedder(_TimmEmbedder):
    """MegaDescriptor-T (WildlifeDatasets) — trained for animal individual re-ID.

    **CC-BY-NC-4.0: banned from anything shipped** by the license rules in
    docs/04-engineering/dependencies.md (non-commercial model weights). Kept
    loadable for offline bake-off evaluation only, which those same rules allow;
    never set ``ACTIVE_EMBEDDER`` to this id on a deployed service.

    Launch compliance (2026-11-16): Snoutbook is a public app, so "deployed"
    includes the free beta. Serving these weights there would break the
    licence even with no money involved, and every embedding it wrote would
    have to be thrown away and recomputed. If MegaDescriptor ever wins the
    bake-off, get a commercial licence from its authors first (and record it
    in dependencies.md); see store-submission/launch-compliance.md.
    """

    hf_model = "hf-hub:BVRA/MegaDescriptor-T-224"
    model_id = "megadesc-t-v1"
