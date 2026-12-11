"""``GET /v1/healthz`` — unauthenticated liveness/readiness probe.

Contract: docs/02-architecture/api-spec.md#get-v1healthz. The response model is
that contract made executable — keep the two in lockstep. ``indexSize`` and
``modelIds`` come from the live pipeline once it is built (Cloud Run's startup
probe only lets traffic through after the lifespan completes).

Anyone gets the status: 200 ``{"status": "ok"}`` or the busy/draining 503 the
app's failover reads. The details (gallery size, queue, reads, model ids) are
for us only (security review M10): with auth off (local/dev), or with
``X-Health-Key`` equal to ``HEALTH_DETAIL_KEY``.
"""

import hmac
from typing import Annotated

from fastapi import APIRouter, Depends, Request
from pydantic import BaseModel, ConfigDict, Field

from app.config import Settings, get_settings
from app.load_guard import ServerBusy

router = APIRouter(tags=["health"])


class ModelIds(BaseModel):
    """Active model ids reported to clients and health checks."""

    detector: str
    embedder: str
    breed: str


class HealthResponse(BaseModel):
    """Shape of the ``/v1/healthz`` payload."""

    # Allow the ``model_ids`` field name (the ``model_`` prefix is otherwise
    # reserved by pydantic) and construction by field name as well as alias.
    model_config = ConfigDict(populate_by_name=True, protected_namespaces=())

    status: str
    # Only with details (see the module docstring); absent otherwise.
    index_size: int | None = Field(default=None, alias="indexSize")
    pipeline_version: str | None = Field(default=None, alias="pipelineVersion")
    model_ids: ModelIds | None = Field(default=None, alias="modelIds")
    # ADR-0032, all optional (absent from older deploys): how this process keeps
    # its gallery copy fresh ("listen" | "ttl"), when it last applied Firestore's
    # state, what that cost in reads since boot, and the scan queue.
    index_mode: str | None = Field(default=None, alias="indexMode")
    index_synced_at: str | None = Field(default=None, alias="indexSyncedAt")
    reads: dict[str, int | str | None] | None = None
    load: dict[str, object] | None = None


def shows_details(request: Request, settings: Settings) -> bool:
    """Whether this caller may see more than the status (M10)."""
    if not settings.auth_enabled:
        return True
    key = settings.health_detail_key
    given = request.headers.get("x-health-key", "")
    return bool(key) and hmac.compare_digest(given.encode(), key.encode())


# ``async`` on purpose (Duet M19): the app gives this check 1.5 s, and as a
# plain ``def`` it would wait for a threadpool thread behind the sync routes
# (H17) exactly when berry is busy. Everything it reads is in memory, /proc or
# a tmpfs file, so it never blocks the loop.
@router.get("/healthz", response_model=HealthResponse, response_model_exclude_none=True)
async def healthz(
    request: Request, settings: Annotated[Settings, Depends(get_settings)]
) -> HealthResponse:
    """Report service health and identity.

    Reads ``indexSize`` / ``modelIds`` from the live pipeline; before it is built
    (or in stub mode with unset models) it falls back to the configured ids and a
    size of 0 — an honest skeleton reading, never a crash.
    """
    guard = getattr(request.app.state, "load_guard", None)
    # Same rules as the heavy routes (ADR-0032), so the app's cached health
    # check moves scans to the fallback before one is refused.
    reason = None if guard is None else guard.busy_reason()
    if reason is not None:
        raise ServerBusy(reason, settings.shed_retry_after_seconds)
    if not shows_details(request, settings):
        return HealthResponse(status="ok")
    pipeline = getattr(request.app.state, "pipeline", None)
    if pipeline is not None:
        ids = pipeline.model_ids
        sync = getattr(pipeline, "sync", None)
        return HealthResponse(
            status="ok",
            index_size=pipeline.index_size,
            pipeline_version=settings.pipeline_version,
            model_ids=ModelIds(detector=ids.detector, embedder=ids.embedder, breed=ids.breed),
            index_mode=None if sync is None else ("listen" if pipeline.listening else "ttl"),
            index_synced_at=None if sync is None else sync.synced_at,
            reads=None if sync is None else sync.as_dict(),
            load=None if guard is None else guard.as_dict(),
        )
    return HealthResponse(
        status="ok",
        index_size=0,
        pipeline_version=settings.pipeline_version,
        model_ids=ModelIds(
            detector=settings.active_detector,
            embedder=settings.active_embedder,
            breed=settings.active_breed,
        ),
    )
