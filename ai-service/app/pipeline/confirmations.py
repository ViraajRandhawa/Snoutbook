"""Scan confirmations (ADR-0036): what a scan leaves behind so the app can ask
"Is this <dog>?", and how an approved "yes" becomes a learned photo.

Pure helpers only. The pipeline owns the state (``RealPipeline._learned``) and
the store owns Firestore; this module is the shared vocabulary between them.
"""

from __future__ import annotations

import hashlib
import secrets
import string
from dataclasses import dataclass
from io import BytesIO
from typing import TYPE_CHECKING, Any

import numpy as np

from app.pipeline.breed_labels import INDIE_LABEL, MIXED_LABEL

if TYPE_CHECKING:
    from PIL.Image import Image

    from app.api.schemas import AreaScore, Candidate
    from app.pipeline.ranking import BreedGuess, DogMeta

# Gallery key of a learned photo: beside the registration photos' own ids, so
# archive, restore and delete treat both alike (ADR-0029/0030).
LEARNED_PREFIX = "c:"

_ID_ALPHABET = string.ascii_letters + string.digits
_OPEN = frozenset({INDIE_LABEL, MIXED_LABEL})
_JPEG_QUALITIES = (85, 75, 65, 50, 35)


def learned_key(conf_id: str) -> str:
    return LEARNED_PREFIX + conf_id


def may_learn(data: dict[str, Any]) -> bool:
    """Whether a confirmation may become a learned photo or a training label. A
    pick only with the person's own opt-in (ADR-0039); "Is this <dog>?" answers,
    which have no ``pick``, as before (ADR-0036)."""
    return "pick" not in data or data.get("trainingOk") is True


def new_scan_id() -> str:
    """A random 20-character id, like a Firestore auto-id."""
    return "".join(secrets.choice(_ID_ALPHABET) for _ in range(20))


def sha256_hex(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def encode_crop(crop: Image, long_side: int, max_bytes: int) -> bytes:
    """The crop as a JPEG, long side <= ``long_side``, at the best quality that
    fits ``max_bytes``. A 512 px JPEG at quality 35 is far below 140 KB, so the
    last attempt always fits in practice; it is returned either way."""
    from PIL import Image as PILImage

    image = crop.convert("RGB")
    width, height = image.size
    scale = long_side / max(width, height)
    if scale < 1:
        size = (max(1, round(width * scale)), max(1, round(height * scale)))
        image = image.resize(size, PILImage.Resampling.LANCZOS)
    data = b""
    for quality in _JPEG_QUALITIES:
        buffer = BytesIO()
        image.save(buffer, format="JPEG", quality=quality, optimize=True)
        data = buffer.getvalue()
        if len(data) <= max_bytes:
            break
    return data


def scan_breed_agreement(
    scan: list[BreedGuess], scan_indie_or_mix: bool, dog: DogMeta | None
) -> float | None:
    """Sum of min(p_scan, p_dog) over the shared labels, rounded to 4 places;
    None when either side has no breed or is Indie/mixed (ADR-0036 § 2)."""
    from app.pipeline.ranking import breed_overlap

    if dog is None or not scan or not dog.breed_top or scan_indie_or_mix or dog.indie_or_mix:
        return None
    if any(g.label in _OPEN for g in scan) or any(g.label in _OPEN for g in dog.breed_top):
        return None
    return round(breed_overlap(scan, dog.breed_top), 4)


def receipt_rows(candidates: list[Candidate]) -> dict[str, dict[str, Any]]:
    """Exactly the rows the response returns: dogId -> score, rank (the row's
    0-based index in ``match.candidates``, as the app sends it) and
    breedAgreement (null when the response leaves it out)."""
    return {
        c.dog_id: {"score": c.score, "rank": rank, "breedAgreement": c.breed_agreement}
        for rank, c in enumerate(candidates)
    }


def receipt_area(area: list[AreaScore]) -> dict[str, dict[str, Any]]:
    """Exactly the area rows a pick=1 response returns (ADR-0038); null where the
    response leaves a number out."""
    return {a.dog_id: {"score": a.score, "breedAgreement": a.breed_agreement} for a in area}


def pack_vector(vector: Any) -> bytes:  # noqa: ANN401 — list or ndarray
    """float32 little-endian bytes: a quarter of a Firestore number array."""
    return np.asarray(vector, dtype="<f4").tobytes()


def unpack_vector(data: bytes) -> list[float]:
    return np.frombuffer(data, dtype="<f4").astype(float).tolist()


def learned_vector(learned: Any, model_id: str) -> list[float] | None:  # noqa: ANN401
    """The learned vector for this model, or None (none yet, skipped, or another
    model's)."""
    if not isinstance(learned, dict) or learned.get("modelId") != model_id:
        return None
    vector = learned.get("vector")
    if not isinstance(vector, bytes | bytearray) or not vector:
        return None
    return unpack_vector(bytes(vector))


def needs_embedding(learned: Any, model_id: str) -> bool:  # noqa: ANN401
    """True when this model has not looked at the crop yet. A skip is an
    answer: a rebuild never re-embeds what was skipped for the same model."""
    return not (isinstance(learned, dict) and learned.get("modelId") == model_id)


@dataclass(frozen=True)
class ConfirmationRecord:
    """An approved "yes" as the store hands it to the pipeline.

    ``crop`` is only filled when the source already had it (the listener);
    a rebuild reads without crops and fetches the few it needs. ``removed``
    means the document left the approved-yes set (deleted)."""

    conf_id: str
    dog_id: str
    created_at: float
    learned: dict[str, Any] | None = None
    crop: bytes | None = None
    removed: bool = False
