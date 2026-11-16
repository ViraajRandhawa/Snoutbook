"""POST /v1/analyze — the scan (thin router: parse -> call -> respond).

Contract: docs/02-architecture/api-spec.md#post-v1analyze. Multipart ``image``
(JPEG <= 4 MB) + optional ``geohash`` soft signal, discarded after ranking (never
stored by the service). ``response_model_exclude_none`` drops the breed block when
the breed stage failed — an omitted estimate, never a faked one.
"""

from __future__ import annotations

from typing import Annotated

from fastapi import APIRouter, File, Form, UploadFile

from app.api.schemas import AnalyzeResponse
from app.deps import AuthedUid, PipelineDep
from app.errors import InvalidImage
from app.pipeline.client_detection import parse_client_detection

router = APIRouter(tags=["scan"])

# Cloud Run allows 32 MB requests; the client compresses to <= 4 MB (ADR-0014).
_MAX_IMAGE_BYTES = 4 * 1024 * 1024


@router.post("/analyze", response_model=AnalyzeResponse, response_model_exclude_none=True)
async def analyze(
    pipeline: PipelineDep,
    _uid: AuthedUid,
    image: Annotated[UploadFile, File()],
    geohash: Annotated[str | None, Form()] = None,
    client_detection: Annotated[str | None, Form(alias="clientDetection")] = None,
) -> AnalyzeResponse:
    data = await image.read()
    if not data:
        raise InvalidImage("The image was empty. Please retake and try again.")
    if len(data) > _MAX_IMAGE_BYTES:
        raise InvalidImage("That photo is too large. Please retake and try again.")
    # The phone's own detection (ADR-0025); malformed means absent, never a 400.
    return pipeline.analyze(data, geohash, parse_client_detection(client_detection))
