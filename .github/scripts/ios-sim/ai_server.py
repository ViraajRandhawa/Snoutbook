"""The real ai-service for the simulator run, with only its models replaced.

Everything after the models is the shipped code: token checks, limits, the
photo gate, the search index, ranking, the database and storage. The models
are the one part a macOS runner can't hold, so three small stand-ins answer in
their exact shapes: the dog fills the picture, and a picture's vector is its
average colour, so photos of one colour are "the same dog".

Never imported by the service. Run from ai-service/ by stack.sh.
"""

from __future__ import annotations

import os
import sys

import numpy as np
import uvicorn
from PIL import Image

sys.path.insert(0, os.getcwd())

from app.pipeline import registry  # noqa: E402
from app.pipeline.detection import RawDetection  # noqa: E402


class SimDetector:
    model_id = "sim-detector"

    def detect(self, image: Image.Image) -> list[RawDetection]:
        return [RawDetection(bbox=(0, 0, image.width, image.height), confidence=0.97)]


class SimEmbedder:
    model_id = "sim-embedder"
    dim = 8

    def embed(self, crop: Image.Image) -> np.ndarray:
        mean = np.asarray(crop.convert("RGB").resize((1, 1)), dtype="float32").reshape(-1)
        vec = np.zeros(self.dim, dtype="float32")
        vec[:3] = mean
        norm = float(np.linalg.norm(vec))
        return vec / norm if norm else vec


class SimBreed:
    model_id = "sim-breed"

    def raw_probs(self, crop: Image.Image) -> dict[int, float]:
        return {208: 0.9, 207: 0.1}  # ImageNet's Labrador and golden retriever


registry._DETECTORS["sim-detector"] = SimDetector
registry._EMBEDDERS["sim-embedder"] = SimEmbedder
registry._BREEDS["sim-breed"] = SimBreed

if __name__ == "__main__":
    # uvicorn hangs up after 5 idle seconds, and a request sent at that moment
    # is lost (run 51920104129). A phone's connection ends at Cloudflare, which
    # waits longer than the app does, and so does this.
    uvicorn.run("app.main:app", host="127.0.0.1", port=int(os.environ["AI_PORT"]), timeout_keep_alive=75)
