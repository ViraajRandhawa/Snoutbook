"""POST /v1/breed — the registration-time breed estimate (thin router).

Contract: docs/02-architecture/api-spec.md#post-v1breed. Multipart ``images``
(1..N JPEGs, each <= 4 MB) of the *same* dog, answered with one aggregated
estimate.

Deliberately not part of ``/v1/analyze``. Analyze asks "who is this?" — it
embeds, searches the gallery, and bands a match. At registration there is no dog
to search for yet, and running a 1:N identity search to read a breed label would
spend the expensive half of the pipeline on a question that never needed it.
Breed is also the one pipeline stage whose failure is designed to be survivable
(docs/03-ai/identification-pipeline.md), which is exactly what makes it safe to
expose on its own.
"""

from __future__ import annotations

from typing import Annotated

from fastapi import APIRouter, File, UploadFile

from app.api.analyze import MAX_SCAN_IMAGE_BYTES
from app.api.schemas import BreedResponse
from app.deps import AuthedUid, GuardDep, PipelineDep, SettingsDep
from app.errors import InvalidImage
from app.load_guard import OWN_CALLS_WAITING

router = APIRouter(tags=["breed"])


@router.post("/breed", response_model=BreedResponse, response_model_exclude_none=True)
async def breed(
    pipeline: PipelineDep,
    settings: SettingsDep,
    guard: GuardDep,
    _uid: AuthedUid,
    images: Annotated[list[UploadFile], File()],
) -> BreedResponse:
    if not images:
        raise InvalidImage("Send at least one photo of the dog.")
    # Bounded by the wizard's own photo cap. The limit is the request's, not the
    # pipeline's: N photos is N classifier passes, and an unbounded list is an
    # unbounded amount of GPU-less CPU work per request.
    if len(images) > settings.breed_max_photos:
        raise InvalidImage(f"Send at most {settings.breed_max_photos} photos.")

    payloads: list[bytes] = []
    for image in images:
        data = await image.read()
        if not data:
            raise InvalidImage("One of the photos was empty. Please retake and try again.")
        if len(data) > MAX_SCAN_IMAGE_BYTES:
            raise InvalidImage("One of the photos is too large. Please retake and try again.")
        payloads.append(data)

    return await guard.run(
        pipeline.breed_from_photos, payloads, uid=_uid, may_wait=OWN_CALLS_WAITING
    )
