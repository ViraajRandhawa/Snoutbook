"""POST /v1/analyze — the scan (thin router: parse -> call -> respond).

Contract: docs/02-architecture/api-spec.md#post-v1analyze. Multipart ``image``
(JPEG <= 4 MB) + optional ``geohash`` soft signal, discarded after ranking (never
stored by the service) + optional ``source`` (camera | gallery), which decides
whether a confident match can be a meet on the pack board (``app/api/meets.py``,
ADR-0031) + optional ``pick``: ``1`` the area's dogs with their scores (ADR-0038),
``2`` no ranking at all, only the checked crop and a receipt (ADR-0044).
``response_model_exclude_none`` drops the breed block when the breed stage
failed — an omitted estimate, never a faked one.
"""

from __future__ import annotations

import asyncio
import logging
from typing import Annotated

from fastapi import APIRouter, Depends, File, Form, UploadFile

from app.admin.board import Board
from app.api.meets import BoardDep, meet_after_scan, offer_pick
from app.api.schemas import AnalyzeResponse
from app.config import Settings, get_settings
from app.deps import AuthedUid, GuardDep, PipelineDep
from app.errors import InvalidImage, RateLimited
from app.load_guard import OWN_CALLS_WAITING
from app.pipeline.client_detection import parse_client_detection

router = APIRouter(tags=["scan"])

# Cloud Run allows 32 MB requests; the client compresses to <= 4 MB (ADR-0014).
MAX_SCAN_IMAGE_BYTES = 4 * 1024 * 1024
# Counting the day's scans may take this long; then the scan goes ahead uncounted.
COUNT_SECONDS = 1.5

logger = logging.getLogger("pawid")


async def refuse_past_the_day(board: Board, uid: str, limit: int) -> None:
    """429 once the account has made ``limit`` scans in 24 hours. Before the scan takes
    its place in the guard, so a slow database holds up nobody else's."""
    if limit <= 0:
        return
    try:
        made = await asyncio.wait_for(asyncio.to_thread(board.scans_today, uid), COUNT_SECONDS)
    except Exception:  # noqa: BLE001 — the scan answers whatever the count does
        logger.warning("the day's scans not counted", exc_info=True)
        return
    if made >= limit:
        raise RateLimited("That's a lot of scans for one day — try again tomorrow.")


@router.post("/analyze", response_model=AnalyzeResponse, response_model_exclude_none=True)
async def analyze(
    pipeline: PipelineDep,
    uid: AuthedUid,
    board: BoardDep,
    guard: GuardDep,
    settings: Annotated[Settings, Depends(get_settings)],
    image: Annotated[UploadFile, File()],
    geohash: Annotated[str | None, Form()] = None,
    client_detection: Annotated[str | None, Form(alias="clientDetection")] = None,
    source: Annotated[str | None, Form()] = None,
    pick: Annotated[str | None, Form()] = None,
) -> AnalyzeResponse:
    data = await image.read()
    if not data:
        raise InvalidImage("The image was empty. Please retake and try again.")
    if len(data) > MAX_SCAN_IMAGE_BYTES:
        raise InvalidImage("That photo is too large. Please retake and try again.")
    await refuse_past_the_day(board, uid, settings.scans_per_day)
    # The phone's own detection (ADR-0025); malformed means absent, never a 400.
    detection = parse_client_detection(client_detection)

    def scan() -> AnalyzeResponse:
        # uid: the scan receipt a confirmation is checked against (ADR-0036).
        if pick == "2":
            # No visual ranking at all (ADR-0044): the app shows the area's dogs by
            # distance; the scan only checks the photo and gives the pick a receipt.
            result = pipeline.analyze_area(data, geohash, detection, uid=uid)
            offer_pick(board, uid, result, source)
            return result
        if pick == "1":
            # The person picks the dog (ADR-0038): the area's dogs come back, and
            # no meet is written now, which would give the answer away.
            result = pipeline.analyze(data, geohash, detection, uid=uid, pick=True)
            offer_pick(board, uid, result, source)
            return result
        result = pipeline.analyze(data, geohash, detection, uid=uid)
        # The pack board (ADR-0031): camera | gallery, absent counts as camera.
        result.meet = meet_after_scan(pipeline, board, uid, result, source)
        return result

    # Off the event loop, one at a time, or 503 SERVER_BUSY (ADR-0032).
    return await guard.run(scan, uid=uid, may_wait=OWN_CALLS_WAITING)
