"""Stage 2 — visual identity embedding (F-010).

One embedder maps a dog crop to an L2-normalized vector; cosine similarity in that
space approximates identity. Candidates sit behind one interface and are chosen by
config (``ACTIVE_EMBEDDER``); the M2 bake-off on ``field-v1`` picks the winner and
answers VQ1 — the make-or-break question (docs/03-ai/embedding-and-search.md).

Preprocessing is part of the model identity: any change is a new ``embeddingModelId``
because it changes the geometry. We use timm's canonical transform for each model so
preprocessing is deterministic and tied to the weights.
"""

from __future__ import annotations

from typing import TYPE_CHECKING, Protocol

if TYPE_CHECKING:
    import numpy as np
    from PIL.Image import Image


class Embedder(Protocol):
    """Loads at startup; ``embed`` runs per crop. ``dim`` = output dimensionality."""

    model_id: str
    dim: int

    def embed(self, crop: Image) -> np.ndarray: ...


class _TimmEmbedder:
    """Shared timm backbone embedder: features head off, L2-normalized output."""

    hf_model = ""
    model_id = "timm-embedder"

    def __init__(self) -> None:
        import timm  # heavy — deferred to startup
        import torch

        self._torch = torch
        model = timm.create_model(self.hf_model, pretrained=True, num_classes=0)
        model.eval()
        self._model = model
        # Read the true feature width rather than assuming it — keeps the vector
        # contract honest if a candidate's backbone differs.
        self.dim = int(model.num_features)
        data_config = timm.data.resolve_model_data_config(model)
        self._transform = timm.data.create_transform(**data_config, is_training=False)

    def embed(self, crop: Image) -> np.ndarray:
        import numpy as np

        tensor = self._transform(crop.convert("RGB")).unsqueeze(0)
        with self._torch.inference_mode():
            features = self._model(tensor)
        vector = features[0].cpu().numpy().astype("float32")
        norm = float(np.linalg.norm(vector))
        if norm > 0.0:
            vector = vector / norm
        return vector


class Dinov2Embedder(_TimmEmbedder):
    """DINOv2 ViT-S/14 (Meta) — 384-d, self-supervised, permissive. Safe baseline."""

    hf_model = "vit_small_patch14_dinov2.lvd142m"
    model_id = "dinov2-s-v1"


class MegaDescriptorEmbedder(_TimmEmbedder):
    """MegaDescriptor-T (WildlifeDatasets) — trained for animal individual re-ID;
    the primary bake-off hypothesis. License terms must be verified before this id
    is activated in config (R-005 / Model Registry gate)."""

    hf_model = "hf-hub:BVRA/MegaDescriptor-T-224"
    model_id = "megadesc-t-v1"
