"""FastAPI application factory.

``uvicorn app.main:app`` serves the service. The factory shape keeps app
construction explicit and test-friendly (no import-time model/index loading —
that belongs in an explicit startup path once it exists, per Coding Standards).
"""

from fastapi import FastAPI

from app.api.health import router as health_router
from app.config import get_settings


def create_app() -> FastAPI:
    """Build and configure the FastAPI app."""
    settings = get_settings()
    app = FastAPI(
        title="PawID AI Service",
        version=settings.pipeline_version,
    )
    # Base path is /v1 (docs/02-architecture/api-spec.md#conventions).
    app.include_router(health_router, prefix="/v1")
    return app


app = create_app()
