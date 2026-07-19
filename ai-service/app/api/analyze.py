"""``POST /v1/analyze`` — the scan endpoint.

Multipart upload (``image`` JPEG ≤ 4 MB; optional ``geohash`` soft signal, used
for ranking and never stored). Auth required. In the F-007 shell the pipeline is
a stub returning the honest empty-index verdict; F-008/9/10 replace it behind
``STUB_PIPELINE`` without touching this contract
(docs/02-architecture/api-spec.md#post-v1analyze).
"""

from __future__ import annotations

from typing import Annotated

from fastapi import APIRouter, Depends, File, Form, Request, UploadFile

from app.api.models import AnalyzeResponse
from app.auth import RequireUid
from app.config import Settings, get_settings
from app.errors import InvalidImage, WarmingUp
from app.pipeline.stub import analyze_stub

router = APIRouter(tags=["scan"])

# Client compresses to ≤ 4 MB (ADR-0014); the service still enforces the cap.
_MAX_IMAGE_BYTES = 4 * 1024 * 1024


async def _read_valid_image(image: UploadFile) -> bytes:
    """Return the upload bytes, or raise ``INVALID_IMAGE``.

    Shell-level validation: presence, JPEG-ish content type, non-empty, size
    cap. Decode-level corruption is caught once the detector lands (F-008)."""
    content_type = image.content_type or ""
    if not content_type.startswith("image/"):
        raise InvalidImage("Upload is not an image.")
    data = await image.read()
    if not data:
        raise InvalidImage("Empty image upload.")
    if len(data) > _MAX_IMAGE_BYTES:
        raise InvalidImage("Image exceeds the 4 MB limit.")
    return data


@router.post("/analyze", response_model=AnalyzeResponse, response_model_exclude_none=True)
async def analyze(
    request: Request,
    uid: RequireUid,
    image: Annotated[UploadFile, File()],
    settings: Annotated[Settings, Depends(get_settings)],
    geohash: Annotated[str | None, Form()] = None,
) -> AnalyzeResponse:
    """Run the scan pipeline over one photo and return band + candidates."""
    await _read_valid_image(image)

    if not settings.stub_pipeline:
        # F-008/9/10 replace this branch with real inference; until then there
        # is nothing to run, so fail honestly rather than fabricate a result.
        raise WarmingUp("Identification pipeline is not available yet.")

    result = analyze_stub(settings)

    request.state.log_extra = {
        "gate": "pass",
        "band": result.match.band,
        "topScore": result.match.candidates[0].score if result.match.candidates else 0.0,
        "margin": 0.0,
        "geohash": geohash is not None,
        "stages": {"detect": 0, "embed": 0, "search": 0, "rank": 0},
        "pipelineVersion": result.pipeline_version,
    }
    return result
