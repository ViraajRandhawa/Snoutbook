"""Meets on the pack board (ADR-0031): who may earn one, and the two small
routes around it. Contract: docs/02-architecture/api-spec.md.

A scan earns a meet only when all of these hold (decided here, written by
``app/admin/scoreboard.py``):

- the photo came from the camera (``source`` is not ``gallery``; an absent
  field counts as camera, so the app always sends it);
- the band is ``high``: the service is confident, not asking;
- the top candidate is not a near-copy of one of the dog's own photos (a raw
  score of ``NEAR_COPY`` or more means a photo of a photo, a screen or the
  registration shot itself, not a dog met in the street);
- the dog is someone else's: never your own. Archived and deleted dogs are never
  candidates (ADR-0029, ADR-0030), so the dog is active;
- the person has not met this dog before (once per person per dog).

A ``mid`` camera scan ("Could this be…?") earns nothing by itself; the dogs it
showed are remembered for ten minutes, and ``POST /v1/meets`` with one of them
is the person saying "yes, that's them".

A scan sent with ``pick=1`` (ADR-0038) never earns one by itself. The dogs the
scan's id is remembered the same ten minutes (not its dogs: which dogs are around
says where the person is), and ``POST /v1/meets`` counts only when that scan's pick
is stored, names that dog and scored below a near copy. One meet per scan.

"Not {name}?" (round 8): ``POST /v1/meets/undo`` takes the person's own pick
back within ten minutes, with everything it counted, and opens the scan's offer
again (``scoreboard.undo_pick``).

A failure of any of this never fails the scan: the scan's answer is the
product, the points are a bonus.
"""

from __future__ import annotations

import logging
from typing import Annotated

from fastapi import APIRouter, BackgroundTasks, Depends, Request

from app.admin.board import CAMERA_OFFER, Board
from app.admin.notifier import NoNotifier, Notifier
from app.admin.scoreboard import Offer
from app.api.schemas import (
    AnalyzeResponse,
    BoardMeRequest,
    BoardMeResponse,
    DogTally,
    MeetRequest,
    MeetResponse,
    MeetSlip,
    UndoRequest,
    UndoResponse,
)
from app.deps import AuthedUid, PipelineDep
from app.errors import RateLimited
from app.pipeline.base import Pipeline

logger = logging.getLogger("pawid")
router = APIRouter(tags=["board"])

# Uncalibrated guard (ADR-0031): band high starts at 0.70, and a second photo of
# the same dog in the street rarely clears 0.95. At or above this it is a copy.
NEAR_COPY = 0.97


def get_board(request: Request) -> Board:
    """The process-wide board set up next to the pipeline (main.py)."""
    return request.app.state.board


BoardDep = Annotated[Board, Depends(get_board)]


def get_notifier(request: Request) -> Notifier:
    """The process-wide push sender (main.py); none means pushes are off."""
    return getattr(request.app.state, "notifier", None) or NoNotifier()


NotifierDep = Annotated[Notifier, Depends(get_notifier)]


def _slip(meet: object) -> MeetSlip | None:
    if meet is None:
        return None
    return MeetSlip(dogId=meet.dog_id, points=meet.points, first=meet.first)  # type: ignore[attr-defined]


def meet_after_scan(
    pipeline: Pipeline, board: Board, uid: str, result: AnalyzeResponse, source: str | None
) -> MeetSlip | None:
    """Record what [result] earns [uid], if anything. Never raises."""
    match = result.match
    if source == "gallery" or match is None or not match.candidates:
        return None
    try:
        if match.band == "high":
            top = match.candidates[0]
            if top.score >= NEAR_COPY:
                return None
            owner = pipeline.dog_registrant(top.dog_id)
            if owner is None or owner == uid:
                return None
            return _slip(board.record_meet(uid, top.dog_id, owner))
        if match.band == "mid":
            board.offer(uid, [c.dog_id for c in match.candidates])
    except Exception:  # noqa: BLE001 — the scan answers whatever the board does
        logger.warning("pack board: meet not recorded", exc_info=True)
    return None


def take_scan(board: Board, uid: str, limit: int) -> None:
    """Refuse a scan past the account's day. A count that fails lets it through."""
    try:
        within = board.take_scan(uid, limit)
    except Exception:  # noqa: BLE001 — the scan answers whatever the board does
        logger.warning("scan not counted", exc_info=True)
        return
    if not within:
        raise RateLimited("That's a lot of scans for one day — try again tomorrow.")


def offer_pick(board: Board, uid: str, result: AnalyzeResponse, source: str | None) -> None:
    """Remember that this pick=1 scan may earn a meet. Never raises. No receipt, no
    pick, so no points (ADR-0038)."""
    if source == "gallery" or result.confirmation is None:
        return
    try:
        board.offer(uid, [], result.confirmation.scan_id)
    except Exception:  # noqa: BLE001 — the scan answers whatever the board does
        logger.warning("pack board: pick not offered", exc_info=True)


def add_after_index(board: Board, uid: str, dog_id: str) -> bool:
    """A dog's checked photo is in search: count the add once. True the first
    time it earned points (the "new dog nearby" push goes then, ADR-0044); an
    add past the day's cap is recorded for 0 points and announces nothing, so
    registering dogs in a loop can't keep pushing to an area. Never raises."""
    try:
        return bool(board.record_add(uid, dog_id))
    except Exception:  # noqa: BLE001 — indexing succeeded whatever the board does
        logger.warning("pack board: add not recorded", exc_info=True)
        return False


@router.post("/meets", response_model=MeetResponse)
def confirm_meet(
    body: MeetRequest,
    pipeline: PipelineDep,
    board: BoardDep,
    notifier: NotifierDep,
    background: BackgroundTasks,
    uid: AuthedUid,
) -> MeetResponse:
    """Confirm a dog: "Yes, that's them" on a "Could this be…?" result, or a stored
    pick (ADR-0038). Only a dog that scan offered, within ten minutes, and never your
    own; anything else is simply no meet (200 with ``meet: null``), the same answer
    as "met before"."""
    offer = _offer_for(board, uid, body.dog_id, body.scan_id)
    if offer is None:
        return MeetResponse(meet=None)
    owner = pipeline.dog_registrant(body.dog_id)
    if owner is None or owner == uid:
        return MeetResponse(meet=None)
    if offer.scan_id is None:
        return MeetResponse(meet=_slip(board.record_meet(uid, body.dog_id, owner)))
    if board.area_picked(uid, body.dog_id, offer.scan_id):
        response = _area_pick(board, uid, body.dog_id, owner, offer.scan_id)
        if response.dog is not None:  # counted: "spotted near you" + the owner's push
            background.add_task(notifier.dog_picked, body.dog_id, uid)
        return response
    if not board.picked(uid, body.dog_id, offer.scan_id, NEAR_COPY):
        return MeetResponse(meet=None)
    meet = board.record_meet(uid, body.dog_id, owner, offer.scan_id)
    if meet is not None:
        board.close_offer(uid, offer.scan_id)  # one meet per scan, whatever is picked next
    return MeetResponse(meet=_slip(meet))


def _offer_for(board: Board, uid: str, dog_id: str, scan_id: str | None) -> Offer | None:
    """The offer this "yes" answers (Duet M12). With the scan's id (newer builds),
    that scan's own offer, so a second scan no longer takes the first one's place
    and a late answer can't land on the wrong scan. A camera scan's offer is kept
    without an id, so a named scan that has no offer of its own may still be
    that. It is looked up itself, not as the newest offer, which a later pick
    scan would hide (sb15's #157 review). A different pick scan's offer never
    is. Without an id (older builds), the newest offer for the dog, as before."""
    if scan_id is None:
        return board.find_offer(uid, dog_id)
    own = board.find_offer(uid, dog_id, scan_id)
    if own is not None:
        return own
    return board.find_offer(uid, dog_id, CAMERA_OFFER)


def _area_pick(board: Board, uid: str, dog_id: str, owner: str, scan_id: str) -> MeetResponse:
    """A pick on a pick=2 scan (ADR-0044): no score to check, the person chose
    from the dogs around. It is a meet (once per person per dog) and one count on
    the dog board (once per person per dog per day). One scan counts once."""
    meet = board.record_meet(uid, dog_id, owner, scan_id)
    tally = board.record_dog_scan(uid, dog_id, scan_id)
    board.close_offer(uid, scan_id)
    dog = (
        None
        if tally is None
        else DogTally(weekPickers=tally.week_pickers, firstThisWeek=tally.first_this_week)
    )
    return MeetResponse(meet=_slip(meet), dog=dog)


@router.post("/meets/undo", response_model=UndoResponse)
def undo_meet(body: UndoRequest, board: BoardDep, uid: AuthedUid) -> UndoResponse:
    """ "Not {name}?": take back the caller's own pick of this scan, made less than
    ten minutes ago and not yet reviewed, with its meet, its points (theirs, the
    first-meet bonus, the owner's) and its count on the dog board, and open the
    scan's offer again. Anything else is ``undone: false`` (200), and the pick
    stands. A Firestore failure is the usual 500: nothing was taken back."""
    undo = board.undo_pick(uid, body.scan_id)
    if undo is None:
        return UndoResponse(undone=False)
    return UndoResponse(undone=True, dogId=undo.dog_id, points=undo.points)


@router.put("/board/me", response_model=BoardMeResponse)
def refresh_my_name(
    board: BoardDep, uid: AuthedUid, body: BoardMeRequest | None = None
) -> BoardMeResponse:
    """Copy the caller's current display name onto the board (after a rename,
    and after the app's launch name check, R12). Nobody can hide: an old
    build's ``showName`` is accepted and ignored, and the answer is always
    ``showName: true``."""
    board.refresh_name(uid)
    return BoardMeResponse(showName=True)
