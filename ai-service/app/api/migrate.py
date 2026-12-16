"""``POST /v1/migrate/claim`` (ADR-0049, plan § 5): the first launch of the Supabase
build hands over the person's Firebase ID token, and their migrated rows move onto the
Supabase user that is calling. Contract: docs/02-architecture/api-spec.md."""

from __future__ import annotations

import logging
from typing import Annotated

import jwt
from fastapi import APIRouter, Depends, Request
from pydantic import BaseModel, ConfigDict, Field

from app.admin.supa.claim import Claimer
from app.deps import AuthedUid
from app.errors import NotFound, PipelineError, Unauthenticated

logger = logging.getLogger("pawid")
router = APIRouter(tags=["migrate"])


class ClaimRequest(BaseModel):
    model_config = ConfigDict(extra="forbid", populate_by_name=True)
    firebase_id_token: str = Field(alias="firebaseIdToken", min_length=20, max_length=4096)


class ClaimResponse(BaseModel):
    claimed: int


class SignInInstead(PipelineError):
    code, status = "SIGN_IN_INSTEAD", 409


class ClaimUnavailable(PipelineError):
    """The old token couldn't be checked for a reason of ours (Google's certificates
    out of reach): the app tries again. A 401 makes it give up for good."""

    code, status = "CLAIM_UNAVAILABLE", 503


def get_claimer(request: Request) -> Claimer:
    claimer = getattr(request.app.state, "claimer", None)
    if claimer is None:  # BACKEND=firebase: there is nothing to claim into
        raise NotFound("Not here.")
    return claimer


@router.post("/migrate/claim", response_model=ClaimResponse)
def claim(
    body: ClaimRequest, uid: AuthedUid, claimer: Annotated[Claimer, Depends(get_claimer)]
) -> ClaimResponse:
    try:
        legacy = claimer.legacy_uid(body.firebase_id_token)
    except jwt.PyJWTError as exc:  # the token itself: final, the app stops asking
        raise Unauthenticated("That old sign-in could not be checked.") from exc
    except Exception as exc:  # ours (no certificates): the app asks again later
        raise ClaimUnavailable("The old sign-in can't be checked right now.") from exc
    moved = claimer.claim(legacy, uid)
    if moved < 0:
        raise SignInInstead("This account has its own sign-in: use it to continue.")
    logger.info("migrate claim: %d rows moved", moved)  # no uids in the log
    return ClaimResponse(claimed=moved)
