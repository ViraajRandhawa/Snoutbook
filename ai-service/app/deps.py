"""FastAPI dependencies: pipeline access, auth, and the rate-limit stub.

Auth (F007-T1): every route except /healthz needs a Firebase ID token. When
AUTH_ENABLED is false (local/dev) the check is bypassed and a fixed dev uid is
returned, so the pipeline is drivable without minting tokens; Cloud Run sets it
true. Token verification uses the Admin SDK, which the FirebaseAdminStore has
already initialized at startup.
"""

from __future__ import annotations

import re
import threading
import time
from collections.abc import Callable
from typing import Annotated

from fastapi import Depends, Request

from app.config import Settings, get_settings
from app.errors import RateLimited, Unauthenticated
from app.load_guard import LoadGuard
from app.pipeline.base import Pipeline

# Only sweep once the dict is big enough for the scan to be worth it — the sweep
# is O(callers) and runs on a request path.
_EVICT_ABOVE = 64


def get_pipeline(request: Request) -> Pipeline:
    """The process-wide pipeline built at startup (stub or real)."""
    return request.app.state.pipeline


class RateLimiter:
    """Per-uid token buckets, in process (one per berry or Modal container).

    Every authenticated call takes a token from the uid's light bucket
    (``limit`` per ``window_seconds``, and as many at once); a call that does
    photo or scan work (``is_heavy``) also takes one from its heavy bucket:
    ``heavy_burst`` at once, then ``heavy_per_minute``. One account can then
    neither keep berry's models busy (security review H7) nor run out of
    requests halfway through adding a dog with all its photos (Duet M10).
    A third bucket holds a day's heavy calls (``heavy_per_day``, coming back
    evenly over the day; 0 = no daily limit).
    A lock guards the buckets: sync routes run in a thread pool (Duet L33).
    """

    def __init__(
        self,
        limit: int,
        window_seconds: int = 60,
        *,
        heavy_burst: int = 30,
        heavy_per_minute: int = 15,
        heavy_per_day: int = 0,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        self._light = (float(limit), limit / window_seconds)
        self._heavy = (float(heavy_burst), heavy_per_minute / 60)
        self._day = (float(heavy_per_day), heavy_per_day / 86_400)
        self._clock = clock
        self._lock = threading.Lock()
        # uid -> [light tokens, heavy tokens, when last topped up, the day's heavy tokens]
        self._buckets: dict[str, list[float]] = {}

    def check(self, uid: str, *, heavy: bool = False) -> None:
        if self._light[0] <= 0:
            return
        with self._lock:
            now = self._clock()
            bucket = self._buckets.get(uid)
            if bucket is None:
                bucket = self._buckets[uid] = [
                    self._light[0],
                    self._heavy[0],
                    now,
                    self._day[0],
                ]
            elapsed = now - bucket[2]
            bucket[0] = min(self._light[0], bucket[0] + elapsed * self._light[1])
            bucket[1] = min(self._heavy[0], bucket[1] + elapsed * self._heavy[1])
            bucket[3] = min(self._day[0], bucket[3] + elapsed * self._day[1])
            bucket[2] = now
            if bucket[0] < 1 or (heavy and self._heavy[0] > 0 and bucket[1] < 1):
                raise RateLimited("You're scanning very fast — give it a moment.")
            if heavy and self._day[0] > 0 and bucket[3] < 1:
                raise RateLimited("That's a lot today — try again in a while.")
            bucket[0] -= 1
            if heavy:
                bucket[1] -= 1
                bucket[3] -= 1
            self._evict_idle(now)

    def _evict_idle(self, now: float) -> None:
        """Drop uids whose buckets have filled up again (BUG-019).

        A full bucket is the same as no bucket, and without this every uid
        that ever called kept an entry: an unbounded dict an attacker grows
        by minting anonymous accounts. Called with the lock held.
        """
        if len(self._buckets) < _EVICT_ABOVE:
            return
        full = max(
            self._light[0] / self._light[1] if self._light[1] else 0.0,
            self._heavy[0] / self._heavy[1] if self._heavy[1] else 0.0,
        )
        size, rate = self._day
        for uid in [
            u
            for u, b in self._buckets.items()
            if now - b[2] >= full and b[3] + (now - b[2]) * rate >= size
        ]:
            del self._buckets[uid]


# Calls that run a model or move a photo (the load guard's routes).
_HEAVY = re.compile(
    r"POST /v1/(analyze|breed|images/check|dogs/[^/]+/photos/[^/]+/index)"
    r"|PUT /v1/(me/avatar|dogs/[^/]+/photos/[^/]+)"
)


def is_heavy(request: Request) -> bool:
    return _HEAVY.fullmatch(f"{request.method} {request.url.path}") is not None


def _verify_token(request: Request, settings: Settings) -> str:
    if not settings.auth_enabled:
        return settings.dev_uid
    header = request.headers.get("Authorization", "")
    if not header.startswith("Bearer "):
        raise Unauthenticated("Sign-in required.")
    token = header.removeprefix("Bearer ").strip()
    if settings.backend == "supabase":
        from app.admin.supa.auth import verify

        try:
            return verify(token, settings.supabase_url)
        except Exception as exc:  # any failure -> one honest 401
            raise Unauthenticated("Your session expired — please sign in again.") from exc
    from firebase_admin import auth  # initialized by FirebaseAdminStore at startup

    try:
        decoded = auth.verify_id_token(token)
    except Exception as exc:  # any SDK failure -> one honest 401
        raise Unauthenticated("Your session expired — please sign in again.") from exc
    return str(decoded["uid"])


def authorized_uid(request: Request, settings: Annotated[Settings, Depends(get_settings)]) -> str:
    """Verify the caller and apply the per-uid rate limit. Returns the uid."""
    uid = _verify_token(request, settings)
    limiter: RateLimiter | None = getattr(request.app.state, "rate_limiter", None)
    if limiter is not None:
        limiter.check(uid, heavy=is_heavy(request))
    return uid


AuthedUid = Annotated[str, Depends(authorized_uid)]
PipelineDep = Annotated[Pipeline, Depends(get_pipeline)]


def get_load_guard(request: Request) -> LoadGuard:
    return request.app.state.load_guard


GuardDep = Annotated[LoadGuard, Depends(get_load_guard)]
# Routes that enforce a configured limit read settings through the dependency
# rather than calling get_settings() directly, so tests can override it.
SettingsDep = Annotated[Settings, Depends(get_settings)]
