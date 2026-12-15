"""Photo uploads through the explicit-photo filter (ADR-0052).

PUT    /v1/dogs/{dogId}/photos/{photoId}  body: the JPEG (image/jpeg, <= 700 KB)
POST   /v1/images/check                   body: {"images": [base64, ...]} (<= 2)
PUT    /v1/me/avatar                      body: the square JPEG (image/jpeg, <= 200 KB)
DELETE /v1/me/avatar

Contract: docs/02-architecture/api-spec.md. The app no longer writes to Storage:
every dog photo comes here, is scored, and is stored by the service (clean ->
public, borderline -> held for review) or refused with 422 PHOTO_NOT_ALLOWED. The
hero and map thumbnail the app derives from the key photo are checked by the
second route, which records their sha256 so the database lets the app write them.

The dog id may be one not registered yet (the early upload, ADR-0045); a dog that
exists must be the caller's. Both checks, the daily cap and the storage cap are
the database's (``photo_upload_check``), so the answer is the same on every box.
"""

from __future__ import annotations

import base64
import binascii
import hashlib
from io import BytesIO
from typing import TYPE_CHECKING, Annotated, Any

from fastapi import APIRouter, Depends, Request
from pydantic import BaseModel, Field
from starlette.concurrency import run_in_threadpool

from app.admin.photo_store import PhotoStore
from app.deps import AuthedUid, GuardDep, SettingsDep
from app.errors import (
    InvalidImage,
    NotFound,
    PhotoNotAllowed,
    RateLimited,
    UploadsUnavailable,
)
from app.jpeg_meta import strip_jpeg_metadata
from app.load_guard import OWN_CALLS_WAITING
from app.logging_config import StageTimer, log_request_summary
from app.pipeline.base import MAX_PIXELS
from app.pipeline.nsfw import NsfwClassifier, verdict

if TYPE_CHECKING:
    from PIL.Image import Image

router = APIRouter(tags=["photos"])

MAX_PHOTO_BYTES = 716_800  # the dog-photos bucket's limit
MAX_INLINE_CHARS = 200_000  # dogs.photo_base64's limit
MAX_AVATAR_BYTES = 204_800  # the avatars bucket's limit
NOT_ALLOWED = "This photo can't be used on Snoutbook."


def get_photo_store(request: Request) -> PhotoStore | None:
    return getattr(request.app.state, "photo_store", None)


def get_nsfw(request: Request) -> NsfwClassifier | None:
    return getattr(request.app.state, "nsfw", None)


PhotoStoreDep = Annotated[PhotoStore | None, Depends(get_photo_store)]
NsfwDep = Annotated[NsfwClassifier | None, Depends(get_nsfw)]


class PhotoUploadResponse(BaseModel):
    photoId: str  # noqa: N815 — wire names are camelCase (api-spec)
    held: bool


class AvatarResponse(BaseModel):
    avatarPath: str  # noqa: N815


class ImagesCheckRequest(BaseModel):
    images: list[str] = Field(min_length=1, max_length=2)


class ImagesCheckResponse(BaseModel):
    ok: bool


def _open(data: bytes, formats: tuple[str, ...]) -> Image:
    from PIL import Image as PILImage

    try:
        image = PILImage.open(BytesIO(data))
        if image.format not in formats or image.width * image.height > MAX_PIXELS:
            raise InvalidImage("Not a photo we can use.")
        image.load()
    except InvalidImage:
        raise
    except Exception as exc:  # any decoder failure is the client's bad bytes
        raise InvalidImage("Not a photo we can use.") from exc
    return image


def _ready(
    store: PhotoStore | None, nsfw: NsfwClassifier | None
) -> tuple[PhotoStore, NsfwClassifier]:
    if store is None or nsfw is None:
        raise UploadsUnavailable(
            "Photo uploads aren't available right now.", detail={"reason": "no_filter"}
        )
    return store, nsfw


@router.put("/dogs/{dog_id}/photos/{photo_id}", response_model=PhotoUploadResponse)
async def upload_photo(
    dog_id: str,
    photo_id: str,
    request: Request,
    store: PhotoStoreDep,
    nsfw: NsfwDep,
    guard: GuardDep,
    settings: SettingsDep,
    uid: AuthedUid,
) -> PhotoUploadResponse:
    store, nsfw = _ready(store, nsfw)
    if int(request.headers.get("content-length") or 0) > MAX_PHOTO_BYTES:
        raise InvalidImage("That photo is too large.", detail={"reason": "too_large"})
    # Where an upload's time goes (sb33): "guard" is the wait for the one model
    # slot plus "model"; "receive" is the body arriving through the tunnel.
    timer = StageTimer()
    size, outcome = 0, "error"
    try:
        with timer("receive"):
            data = await request.body()
        size = len(data)
        if not data or len(data) > MAX_PHOTO_BYTES:
            raise InvalidImage("That photo is too large.", detail={"reason": "too_large"})
        image = await run_in_threadpool(_open, data, ("JPEG",))  # decode off the loop (H17)
        # before the model: an unwalkable file costs nothing; off the loop, as a
        # worst-case file takes a third of a second (sb15's review of #186)
        clean = await run_in_threadpool(strip_jpeg_metadata, data)
        with timer("check"):
            reason = await run_in_threadpool(store.upload_check, uid, dog_id, photo_id)
        if reason in ("bad-name", "not-your-dog", "exists"):
            raise NotFound("No such dog, or it isn't yours.")
        if reason == "daily-cap":
            raise RateLimited(
                "That's a lot of photos for one day. Try again tomorrow.",
                detail={"reason": "daily_cap"},
            )
        if reason is not None:
            raise UploadsUnavailable(
                "Photo uploads are paused for now.", detail={"reason": "storage_cap"}
            )

        def score() -> float:
            with timer("model"):
                return nsfw.scores([image])[0]

        with timer("guard"):
            p = await guard.run(score, uid=uid, may_wait=OWN_CALLS_WAITING)
        v = verdict(p, settings.nsfw_hold_at, settings.nsfw_reject_at)
        with timer("store"):
            await run_in_threadpool(
                store.put,
                uid,
                dog_id,
                photo_id,
                clean,
                verdict=v,
                score=p,
                model_id=nsfw.model_id,
            )
        outcome = v
    except Exception as exc:
        outcome = type(exc).__name__
        raise
    finally:
        log_request_summary(
            route="/v1/dogs/photos",
            elapsedMs=timer.elapsed_ms,
            stages=timer.stages,
            bytes=size,
            outcome=outcome,
        )
    if v == "rejected":
        raise PhotoNotAllowed(NOT_ALLOWED)
    return PhotoUploadResponse(photoId=photo_id, held=v == "held")


@router.post("/images/check", response_model=ImagesCheckResponse)
async def check_images(
    body: ImagesCheckRequest,
    store: PhotoStoreDep,
    nsfw: NsfwDep,
    guard: GuardDep,
    settings: SettingsDep,
    uid: AuthedUid,
) -> ImagesCheckResponse:
    """A hero or map thumbnail is public the moment it is written, so here a
    borderline score is a refusal too: nothing is held for review."""
    store, nsfw = _ready(store, nsfw)
    timer = StageTimer()
    outcome = "error"
    try:
        images: list[Any] = []

        def decode() -> None:
            for text in body.images:
                if not text or len(text) > MAX_INLINE_CHARS:
                    raise InvalidImage("Not a photo we can use.")
                try:
                    raw = base64.b64decode(text, validate=True)
                except (binascii.Error, ValueError) as exc:
                    raise InvalidImage("Not a photo we can use.") from exc
                images.append(_open(raw, ("JPEG",)))  # no PNG: alpha hid pixels (M39)

        with timer("decode"):
            await run_in_threadpool(decode)  # off the event loop (H17)

        def score() -> list[float]:
            with timer("model"):
                return nsfw.scores(images)

        with timer("guard"):
            scores = await guard.run(score, uid=uid, may_wait=OWN_CALLS_WAITING)
        outcome = "ok"
    except Exception as exc:
        outcome = type(exc).__name__
        raise
    finally:
        log_request_summary(
            route="/v1/images/check",
            elapsedMs=timer.elapsed_ms,
            stages=timer.stages,
            outcome=outcome,
        )
    if any(s >= settings.nsfw_hold_at for s in scores):
        raise PhotoNotAllowed(NOT_ALLOWED)
    await run_in_threadpool(
        store.vouch_images,
        uid,
        [
            (hashlib.sha256(t.encode()).hexdigest(), s)
            for t, s in zip(body.images, scores, strict=True)
        ],
    )
    return ImagesCheckResponse(ok=True)


@router.put("/me/avatar", response_model=AvatarResponse)
async def upload_avatar(
    request: Request,
    store: PhotoStoreDep,
    nsfw: NsfwDep,
    guard: GuardDep,
    settings: SettingsDep,
    uid: AuthedUid,
) -> AvatarResponse:
    """The caller's profile photo. It is public the moment it is stored and nobody
    reviews it, so a borderline score is a refusal too, as for heroes."""
    store, nsfw = _ready(store, nsfw)
    if int(request.headers.get("content-length") or 0) > MAX_AVATAR_BYTES:
        raise InvalidImage("That photo is too large.", detail={"reason": "too_large"})
    data = await request.body()
    if not data or len(data) > MAX_AVATAR_BYTES:
        raise InvalidImage("That photo is too large.", detail={"reason": "too_large"})
    image = await run_in_threadpool(_open, data, ("JPEG",))  # decode off the loop (H17)
    clean = await run_in_threadpool(strip_jpeg_metadata, data)  # off the loop
    reason = await run_in_threadpool(store.avatar_check, uid)
    if reason == "no-profile":
        raise NotFound("Set your name first.")
    if reason == "daily-cap":
        raise RateLimited(
            "That's a lot of photos for one day. Try again tomorrow.",
            detail={"reason": "daily_cap"},
        )
    if reason is not None:
        raise UploadsUnavailable(
            "Photo uploads are paused for now.", detail={"reason": "storage_cap"}
        )

    def score() -> float:
        return nsfw.scores([image])[0]

    p = await guard.run(score, uid=uid, may_wait=OWN_CALLS_WAITING)
    v = verdict(p, settings.nsfw_hold_at, settings.nsfw_reject_at)
    path = await run_in_threadpool(
        store.put_avatar, uid, clean, verdict=v, score=p, model_id=nsfw.model_id
    )
    if path is None:
        raise PhotoNotAllowed(NOT_ALLOWED)
    return AvatarResponse(avatarPath=path)


@router.delete("/me/avatar", status_code=204)
async def remove_avatar(store: PhotoStoreDep, uid: AuthedUid) -> None:
    if store is None:
        raise UploadsUnavailable(
            "Photo uploads aren't available right now.", detail={"reason": "no_filter"}
        )
    await run_in_threadpool(store.remove_avatar, uid)
