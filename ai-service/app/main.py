"""FastAPI application factory.

``uvicorn app.main:app`` serves the service. The factory shape keeps app
construction explicit and test-friendly (no import-time model/index loading —
that belongs in an explicit startup path once it exists, per Coding Standards).

Assembly order: configure JSON logging, build the app, wire the error-envelope
handlers and the per-request logging middleware, then mount the ``/v1`` routers.
"""

from fastapi import FastAPI

from app.api.analyze import router as analyze_router
from app.api.health import router as health_router
from app.api.index import router as index_router
from app.config import get_settings
from app.errors import register_error_handlers
from app.logging_setup import configure_logging, register_request_logging


def create_app() -> FastAPI:
    """Build and configure the FastAPI app."""
    settings = get_settings()
    configure_logging(settings.env)

    app = FastAPI(
        title="PawID AI Service",
        version=settings.pipeline_version,
    )
    register_error_handlers(app)
    register_request_logging(app)

    # Base path is /v1 (docs/02-architecture/api-spec.md#conventions).
    app.include_router(health_router, prefix="/v1")
    app.include_router(analyze_router, prefix="/v1")
    app.include_router(index_router, prefix="/v1")
    return app


app = create_app()
