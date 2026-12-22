"""Typed pipeline exceptions + the single FastAPI handler layer that maps them
to the wire error envelope.

Envelope shape is owned by the API Spec (docs/02-architecture/api-spec.md#error-
envelope-all-non-2xx):

    { "error": { "code": "NO_DOG_DETECTED", "message": "...", "detail": {...}? } }

Rules (docs/04-engineering/errors-and-logging.md#ai-service-errors): no bare
except; inputs are never trusted (validation failures are 4xx, not 500s); the
catch-all returns INTERNAL with a requestId and logs the traceback.
"""

from __future__ import annotations

import logging
from typing import Any

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse

logger = logging.getLogger("pawid")


class PipelineError(Exception):
    """Base for every error that maps directly to an API error-envelope code."""

    code: str = "INTERNAL"
    status: int = 500

    def __init__(self, message: str, detail: dict[str, Any] | None = None) -> None:
        super().__init__(message)
        self.message = message
        self.detail = detail

    def envelope(self) -> dict[str, Any]:
        error: dict[str, Any] = {"code": self.code, "message": self.message}
        if self.detail is not None:
            error["detail"] = self.detail
        return {"error": error}


class InvalidImage(PipelineError):
    code, status = "INVALID_IMAGE", 400


class Unauthenticated(PipelineError):
    code, status = "UNAUTHENTICATED", 401


class NotFound(PipelineError):
    code, status = "NOT_FOUND", 404


class Conflict(PipelineError):
    """The request is fine but the state forbids it (``detail.reason`` says why)."""

    code, status = "CONFLICT", 409


class NoDogDetected(PipelineError):
    code, status = "NO_DOG_DETECTED", 422


class LowQuality(PipelineError):
    code, status = "LOW_QUALITY", 422

    def __init__(self, reason: str, message: str | None = None) -> None:
        # reason ∈ {too_small, too_blurry} — drives the app's targeted retake tip.
        super().__init__(message or f"Image unusable: {reason}", detail={"reason": reason})
        self.reason = reason


class PhotoNotAllowed(PipelineError):
    """The explicit-photo filter refused it (ADR-0052). The app shows its own copy."""

    code, status = "PHOTO_NOT_ALLOWED", 422


class UploadsUnavailable(PipelineError):
    """Photo uploads are off: no filter loaded here, or the storage cap is reached
    (``detail.reason``: ``no_filter`` | ``storage_cap``)."""

    code, status = "UPLOADS_UNAVAILABLE", 503


class RateLimited(PipelineError):
    code, status = "RATE_LIMITED", 429


class ServiceWarmingUp(PipelineError):
    code, status = "WARMING_UP", 503


def _log_context(request: Request) -> dict[str, Any]:
    return {"requestId": getattr(request.state, "request_id", "unknown"), "route": request.url.path}


def register_error_handlers(app: FastAPI) -> None:
    """Attach the envelope handlers. Called once from the app factory."""

    @app.exception_handler(PipelineError)
    async def _pipeline_error(request: Request, exc: PipelineError) -> JSONResponse:
        # 4xx client-fault errors log at INFO (expected traffic, not incidents);
        # 5xx carry a traceback (below via the catch-all, but a raised 500 too).
        # A deliberate 503 (shedding, draining) sets its own level: it is the
        # Pi protecting the game server, not an incident.
        level = getattr(exc, "log_level", None) or (
            logging.ERROR if exc.status >= 500 else logging.INFO
        )
        extra = _log_context(request)
        reason = getattr(exc, "reason", None)
        if reason:  # which rule shed it (cpu, load, memory...): the log alone can say
            extra["reason"] = reason
        logger.log(level, "%s: %s", exc.code, exc.message, extra=extra)
        return JSONResponse(
            status_code=exc.status,
            content=exc.envelope(),
            headers=getattr(exc, "headers", None),
        )

    @app.exception_handler(RequestValidationError)
    async def _validation_error(request: Request, exc: RequestValidationError) -> JSONResponse:
        # Malformed multipart / missing fields — a client fault, never a 500.
        err = InvalidImage("The request could not be read.")
        logger.info("INVALID_IMAGE: validation", extra=_log_context(request))
        return JSONResponse(status_code=err.status, content=err.envelope())

    @app.exception_handler(Exception)
    async def _catch_all(request: Request, exc: Exception) -> JSONResponse:
        # Never leak internals to the client; the detail lives only in the log.
        logger.exception("INTERNAL: unhandled", extra=_log_context(request))
        internal = PipelineError("Something went wrong. Please try again.")
        return JSONResponse(status_code=500, content=internal.envelope())
