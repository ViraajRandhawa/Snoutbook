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

    from app.pipeline.client_detection import ClientDetection


class ModelIds(NamedTuple):
    detector: str
    embedder: str
    breed: str


def canonical_storage_path(dog_id: str, photo_id: str) -> str:
    """The one Storage layout a body/face photo may live at (data-model.md).

    Derived, never accepted from a caller (BUG-009): the index endpoint used to
    take ``storagePath`` from the request body and hand it straight to Storage,
    so any readable object — the live service accepted ``../../../etc/passwd``
    verbatim — could be embedded and filed under any dog. The app has always had
    exactly this path in hand, so accepting it was attack surface for no
    capability. Mirrors ``FirestoreDogRepository._uploadPhoto``.
    """
    return f"dogs/{dog_id}/photos/{photo_id}.jpg"


class Pipeline(Protocol):
    """What the routers call. Implementations own their own model/index state."""

    def analyze(
        self,
        image_bytes: bytes,
        geohash: str | None,
        client_detection: ClientDetection | None = None,
        uid: str | None = None,
        pick: bool = False,
    ) -> AnalyzeResponse: ...

    def analyze_area(
        self,
        image_bytes: bytes,
        geohash: str | None,
        client_detection: ClientDetection | None = None,
        uid: str | None = None,
    ) -> AnalyzeResponse:
        """A pick=2 scan (ADR-0044): the dog checked and cropped, its area's dogs
        on the receipt, no breed, no match, no score."""
        ...

    def breed_from_photos(self, images: list[bytes]) -> BreedResponse: ...

    def index_photo(self, dog_id: str, photo_id: str) -> IndexResponse: ...

    def dog_registrant(self, dog_id: str) -> str | None:
        """The uid that registered ``dog_id`` — the index routes' authorization
        primitive (BUG-009). None when the dog does not exist."""
        ...

    def delete_photo(self, dog_id: str, photo_id: str) -> DeleteResponse: ...

    def remove_dog(self, dog_id: str) -> DeleteResponse:
        """Take every photo of a dog out of search at once (archive/delete, ADR-0029)."""
        ...

    @property
    def index_size(self) -> int: ...

    @property
    def model_ids(self) -> ModelIds: ...


# Largest image decoded (width x height), checked from the header before any
# pixel is read: a few-KB file can declare a 50k x 50k canvas (Duet H16).
MAX_PIXELS = 40_000_000


# What a client may send (security review H8): the app has sent JPEG only since
# July 2026 (image_pipeline.dart), and each extra Pillow decoder is attack surface.
CLIENT_FORMATS = ("JPEG",)


def decode_image(data: bytes, formats: tuple[str, ...] | None = CLIENT_FORMATS) -> Image:
    """Decode upload bytes to an RGB image, or raise ``InvalidImage`` (400).

    Inputs are never trusted (Errors & Logging): an unreadable or truncated upload
    is a client fault, not a 500. Uses Pillow only — no torch — so both pipelines
    (stub and real) validate identically. ``formats=None`` takes any format
    Pillow reads: only for bytes the service stored itself.
    """
    from io import BytesIO

    from PIL import Image, UnidentifiedImageError

    try:
        image = Image.open(BytesIO(data), formats=formats)
        if image.width * image.height > MAX_PIXELS:
            raise ValueError("too many pixels")
        image.load()  # force decode now so truncation raises here, not downstream
    except (UnidentifiedImageError, OSError, ValueError) as exc:
        raise InvalidImage("The image could not be read. Please retake and try again.") from exc
    return image.convert("RGB")
