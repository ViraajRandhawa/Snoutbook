"""Pipeline protocol + shared image decode.

Two implementations satisfy ``Pipeline``: ``RealPipeline`` (models + FAISS) and
``StubPipeline`` (shaped fakes behind STUB_PIPELINE). The routers depend only on
this protocol, so swapping stub<->real never touches a router (F-007 shape).
"""

from __future__ import annotations

from typing import TYPE_CHECKING, NamedTuple, Protocol

from app.api.schemas import AnalyzeResponse, BreedResponse, DeleteResponse, IndexResponse
from app.errors import InvalidImage

if TYPE_CHECKING:
    from PIL.Image import Image


class ModelIds(NamedTuple):
    detector: str
    embedder: str
    breed: str


class Pipeline(Protocol):
    """What the routers call. Implementations own their own model/index state."""

    def analyze(self, image_bytes: bytes, geohash: str | None) -> AnalyzeResponse: ...

    def breed_from_photos(self, images: list[bytes]) -> BreedResponse: ...

    def index_photo(self, dog_id: str, photo_id: str, storage_path: str) -> IndexResponse: ...

    def delete_photo(self, dog_id: str, photo_id: str) -> DeleteResponse: ...

    @property
    def index_size(self) -> int: ...

    @property
    def model_ids(self) -> ModelIds: ...


def decode_image(data: bytes) -> Image:
    """Decode upload bytes to an RGB image, or raise ``InvalidImage`` (400).

    Inputs are never trusted (Errors & Logging): an unreadable or truncated upload
    is a client fault, not a 500. Uses Pillow only — no torch — so both pipelines
    (stub and real) validate identically.
    """
    from io import BytesIO

    from PIL import Image, UnidentifiedImageError

    try:
        image = Image.open(BytesIO(data))
        image.load()  # force decode now so truncation raises here, not downstream
    except (UnidentifiedImageError, OSError, ValueError) as exc:
        raise InvalidImage("The image could not be read. Please retake and try again.") from exc
    return image.convert("RGB")
