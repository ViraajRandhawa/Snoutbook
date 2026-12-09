"""FastAPI dependencies: pipeline access, auth, and the rate-limit stub.

Auth (F007-T1): every route except /healthz needs a Firebase ID token. When
AUTH_ENABLED is false (local/dev) the check is bypassed and a fixed dev uid is
returned, so the pipeline is drivable without minting tokens; Cloud Run sets it
true. Token verification uses the Admin SDK, which the FirebaseAdminStore has
already initialized at startup.
"""

from __future__ import annotations

import time
from collections import defaultdict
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
    """In-process fixed-window per-uid counter (a stub — Cloud Run/Memorystore is
    the real story, out of F-007 scope). Per-app instance, so tests reset it."""

    def __init__(self, limit: int, window_seconds: int = 60) -> None:
        self._limit = limit
        self._window = window_seconds
        self._hits: dict[str, list[float]] = defaultdict(list)

    def check(self, uid: str) -> None:
        if self._limit <= 0:
            return
        now = time.monotonic()
        recent = [t for t in self._hits[uid] if now - t < self._window]
        if len(recent) >= self._limit:
            raise RateLimited("You're scanning very fast — give it a moment.")
        recent.append(now)
        self._hits[uid] = recent
        self._evict_idle(now)

    def _evict_idle(self, now: float) -> None:
        """Drop uids with no hits inside the window (BUG-019).

        ``_hits`` is a ``defaultdict``, so every uid that ever made a request
        kept an entry forever — an unbounded dict on a long-lived container,
        and one an attacker can grow at will by minting anonymous accounts.
        Sweeping on write keeps it proportional to *active* callers rather than
        to every caller there has ever been.
        """
        if len(self._hits) < _EVICT_ABOVE:
            return
        for uid in [
            u for u, hits in self._hits.items() if not hits or now - hits[-1] >= self._window
        ]:
            del self._hits[uid]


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
        limiter.check(uid)
    return uid


AuthedUid = Annotated[str, Depends(authorized_uid)]
PipelineDep = Annotated[Pipeline, Depends(get_pipeline)]


def get_load_guard(request: Request) -> LoadGuard:
    return request.app.state.load_guard  # type: ignore[no-any-return]


GuardDep = Annotated[LoadGuard, Depends(get_load_guard)]
# Routes that enforce a configured limit read settings through the dependency
# rather than calling get_settings() directly, so tests can override it.
SettingsDep = Annotated[Settings, Depends(get_settings)]
