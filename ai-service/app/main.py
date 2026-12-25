"""FastAPI application factory + startup wiring.

``uvicorn app.main:app`` serves the service. Stub mode builds its (torch-free)
pipeline in the factory so ``TestClient`` needs no lifespan; real mode defers model
loading to the lifespan startup path — never at import time (Coding Standards §
Python structure) — so importing this module never loads torch weights.
"""

from __future__ import annotations

import logging
import re
import uuid
from collections.abc import AsyncIterator, Awaitable, Callable
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request, Response
from fastapi.responses import JSONResponse

from app.admin.board import RecordingBoard
from app.admin.dog_eraser import RecordingDogEraser
from app.admin.notifier import RecordingNotifier
from app.admin.photo_eraser import InMemoryPhotoEraser
from app.admin.photo_store import InMemoryPhotoStore
from app.api.account import router as account_router
from app.api.analyze import MAX_SCAN_IMAGE_BYTES
from app.api.analyze import router as analyze_router
from app.api.breed import router as breed_router
from app.api.dogs import router as dogs_router
from app.api.health import router as health_router
from app.api.index import router as index_router
from app.api.meets import router as meets_router
from app.api.migrate import router as migrate_router
from app.api.photos import MAX_AVATAR_BYTES, MAX_INLINE_CHARS, MAX_PHOTO_BYTES
from app.api.photos import router as photos_router
from app.body_limit import BodyLimit
from app.config import Settings, get_settings
from app.deps import RateLimiter
from app.errors import PipelineError, register_error_handlers
from app.load_guard import LoadGuard
from app.logging_config import setup_logging
from app.pipeline.nsfw import StubNsfw
from app.service import build_pipeline

logger = logging.getLogger("pawid")


@asynccontextmanager
async def lifespan(app: FastAPI) -> AsyncIterator[None]:
    # Real mode loads models here (the explicit startup path). Stub mode already
    # set the pipeline in the factory, so this is a no-op for it.
    if getattr(app.state, "pipeline", None) is None:
        app.state.pipeline = build_pipeline(get_settings())
    settings = get_settings()
    if settings.backend == "supabase":
        _supabase_services(app, settings)
    if getattr(app.state, "nsfw", None) is None:
        from app.pipeline.nsfw import build_nsfw

        app.state.nsfw = build_nsfw(settings.active_nsfw)  # None: uploads answer 503
    if getattr(app.state, "dog_eraser", None) is None:
        # After the pipeline: its FirebaseAdminStore initialises the Admin SDK.
        from app.admin.dog_eraser import FirestoreDogEraser

        app.state.dog_eraser = FirestoreDogEraser()
    if getattr(app.state, "photo_eraser", None) is None:
        from app.admin.photo_eraser import FirestorePhotoEraser

        app.state.photo_eraser = FirestorePhotoEraser()
    if getattr(app.state, "board", None) is None:
        from app.admin.board import FirestoreBoard

        app.state.board = FirestoreBoard()
    if getattr(app.state, "notifier", None) is None and settings.push_enabled:
        from app.admin.notifier import FirestoreNotifier

        app.state.notifier = FirestoreNotifier()
    # ADR-0032: on berry, Firestore listeners keep the gallery copy fresh.
    start = getattr(app.state.pipeline, "start_listening", None)
    if start is not None:
        start()
    welcome = None
    if settings.backend == "supabase" and (
        settings.welcome_emails or settings.waitlist_emails or settings.play_invites
    ):
        welcome = _welcome_worker(settings)
    yield
    if welcome is not None:
        welcome.stop()
    stop = getattr(app.state.pipeline, "stop_listening", None)
    if stop is not None:
        stop()


def _supabase_services(app: FastAPI, settings: Settings) -> None:
    """BACKEND=supabase (ADR-0049): the same services on Postgres, Storage
    and APNs. Anything already set (tests) is kept."""
    from app.admin.supa import shared
    from app.admin.supa.board import SupabaseBoard
    from app.admin.supa.eraser import SupabaseDogEraser, SupabasePhotoEraser
    from app.admin.supa.push import ApnsSender, SupabaseNotifier

    db, storage = shared(settings)
    if getattr(app.state, "dog_eraser", None) is None:
        app.state.dog_eraser = SupabaseDogEraser(db, storage)
    if getattr(app.state, "photo_eraser", None) is None:
        app.state.photo_eraser = SupabasePhotoEraser(db, storage)
    if getattr(app.state, "board", None) is None:
        app.state.board = SupabaseBoard(db)
    if getattr(app.state, "photo_store", None) is None:
        from app.admin.supa.photos import SupabasePhotoStore

        app.state.photo_store = SupabasePhotoStore(db, storage)
    if getattr(app.state, "claimer", None) is None:
        from app.admin.supa.claim import Claimer

        app.state.claimer = Claimer(db, settings.firebase_project_id)
    if getattr(app.state, "notifier", None) is None and settings.push_enabled:
        sender = ApnsSender.from_settings(settings)
        if sender is None:
            from app.admin.notifier import NoNotifier

            logger.warning("push: no APNs key configured; pushes are off")
            app.state.notifier = NoNotifier()
        else:
            app.state.notifier = SupabaseNotifier(db, sender)


def _welcome_worker(settings: Settings):  # noqa: ANN202 — welcome.Worker | None
    """Start sending queued welcome, waitlist and invite emails; without a key, scans still work."""
    from app.admin.supa import shared, welcome

    try:
        worker = welcome.from_settings(settings, shared(settings)[0])
    except (OSError, RuntimeError):
        logger.exception("welcome: not started")
        return None
    worker.start()
    return worker


def _install_request_id(app: FastAPI) -> None:
    @app.middleware("http")
    async def request_id(
        request: Request, call_next: Callable[[Request], Awaitable[Response]]
    ) -> Response:
        # BodyLimit (outermost) already chose one; keep it.
        request.state.request_id = getattr(request.state, "request_id", None) or uuid.uuid4().hex
        response = await call_next(request)
        response.headers["X-Request-Id"] = request.state.request_id
        return response


class Draining(PipelineError):
    code, status = "DRAINING", 503
    log_level = logging.INFO  # deliberate, not an incident


def _install_drain(app: FastAPI, settings: Settings) -> None:
    """AI_DRAIN (ADR-0032): every route answers 503, healthz included, so the
    app's health check sends scans to the fallback while berry is worked on."""

    @app.middleware("http")
    async def drain(
        request: Request, call_next: Callable[[Request], Awaitable[Response]]
    ) -> Response:
        if settings.ai_drain:
            err = Draining("The service is being maintained. Please try again.")
            return JSONResponse(
                status_code=err.status,
                content=err.envelope(),
                headers={"Retry-After": str(settings.shed_retry_after_seconds)},
            )
        return await call_next(request)


_PHOTO_PUT = re.compile(r"/v1/dogs/[^/]+/photos/[^/]+")


def _body_cap(settings: Settings) -> Callable[[str], int]:
    """Largest body each route takes (security review C1): a scan's one photo,
    the breed check's ``breed_max_photos``, one photo or avatar upload, two
    inline thumbnails, and 16 KB for the JSON routes. 64 KB covers form fields."""
    slack = 64 * 1024

    def limit_for(path: str) -> int:
        if path == "/v1/analyze":
            return MAX_SCAN_IMAGE_BYTES + slack
        if path == "/v1/breed":
            return settings.breed_max_photos * MAX_SCAN_IMAGE_BYTES + slack
        if _PHOTO_PUT.fullmatch(path):
            return MAX_PHOTO_BYTES
        if path == "/v1/me/avatar":
            return MAX_AVATAR_BYTES
        if path == "/v1/images/check":
            return 2 * MAX_INLINE_CHARS + slack
        return 16 * 1024

    return limit_for


def create_app(settings: Settings | None = None) -> FastAPI:
    """Build and configure the FastAPI app."""
    settings = settings or get_settings()
    setup_logging(settings.env)
    # The interactive docs and the schema are for local work: with auth on
    # they are not served at all (Duet L35).
    docs = not settings.auth_enabled
    app = FastAPI(
        title="Snoutbook AI Service",
        version=settings.pipeline_version,
        lifespan=lifespan,
        docs_url="/docs" if docs else None,
        redoc_url="/redoc" if docs else None,
        openapi_url="/openapi.json" if docs else None,
    )

    register_error_handlers(app)
    _install_drain(app, settings)
    _install_request_id(app)
    # Outermost: before any byte is read (security review C1).
    app.add_middleware(
        BodyLimit,
        limit_for=_body_cap(settings),
        deadline=settings.body_deadline_seconds,
        require_bearer=settings.auth_enabled,
        open_paths=frozenset({"/v1/healthz"}),
    )
    app.state.load_guard = LoadGuard(settings)
    app.state.rate_limiter = RateLimiter(
        settings.rate_limit_per_uid,
        heavy_burst=settings.rate_limit_heavy_burst,
        heavy_per_minute=settings.rate_limit_heavy_per_minute,
        heavy_per_day=settings.rate_limit_heavy_per_day,
    )

    # Base path is /v1 (docs/02-architecture/api-spec.md#conventions).
    app.include_router(health_router, prefix="/v1")
    app.include_router(analyze_router, prefix="/v1")
    app.include_router(breed_router, prefix="/v1")
    app.include_router(index_router, prefix="/v1")
    app.include_router(dogs_router, prefix="/v1")
    app.include_router(meets_router, prefix="/v1")
    app.include_router(migrate_router, prefix="/v1")
    app.include_router(photos_router, prefix="/v1")
    app.include_router(account_router, prefix="/v1")

    # Stub pipeline is cheap and torch-free: build it now so TestClient (which may
    # skip the lifespan) still has a pipeline. Real mode waits for lifespan.
    if settings.stub_pipeline:
        app.state.pipeline = build_pipeline(settings)
        app.state.dog_eraser = RecordingDogEraser()
        app.state.photo_eraser = InMemoryPhotoEraser()
        app.state.board = RecordingBoard()
        app.state.notifier = RecordingNotifier()
        app.state.nsfw = StubNsfw()
        app.state.photo_store = InMemoryPhotoStore()
    else:
        app.state.pipeline = None

    return app


app = create_app()
