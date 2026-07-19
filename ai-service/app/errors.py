"""Typed service errors and the FastAPI handlers that render them.

Every non-2xx response the service emits is the api-spec error envelope
(docs/02-architecture/api-spec.md#error-envelope-all-non-2xx)::

    { "error": { "code": "NO_DOG_DETECTED", "message": "…", "detail": {…}? } }

Pipeline/service code raises a typed :class:`ServiceError`; one handler layer
turns it into that envelope. The catch-all turns anything else into a 500
``INTERNAL`` with the request id, so an unclassified bug never leaks a stack
trace or a bare FastAPI error shape to a client (docs/04-engineering/
errors-and-logging.md#ai-service-errors). The wire vocabulary here is closed —
adding a ``code`` is a contract change (decision-log line + both sides move).
"""

from __future__ import annotations

import logging
from typing import Any

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette.exceptions import HTTPException as StarletteHTTPException

logger = logging.getLogger("pawid.ai")


class ServiceError(Exception):
    """Base class for every failure that maps to an error-envelope code.

    Subclasses fix ``code`` and ``http_status``; instances carry a
    human-readable ``message`` and an optional ``detail`` map (e.g. the
    ``reason`` on ``LOW_QUALITY``).
    """

    code: str = "INTERNAL"
    http_status: int = 500

    def __init__(self, message: str, *, detail: dict[str, Any] | None = None) -> None:
        super().__init__(message)
        self.message = message
        self.detail = detail


class InvalidImage(ServiceError):
    """400 — the upload is unreadable, oversized, or absent."""

    code = "INVALID_IMAGE"
    http_status = 400


class Unauthenticated(ServiceError):
    """401 — the Firebase ID token is missing, malformed, or rejected."""

    code = "UNAUTHENTICATED"
    http_status = 401


class NotFound(ServiceError):
    """404 — an unknown dogId/photoId on an index call."""

    code = "NOT_FOUND"
    http_status = 404


class NoDogDetected(ServiceError):
    """422 — the quality gate found no dog in the frame."""

    code = "NO_DOG_DETECTED"
    http_status = 422


class LowQuality(ServiceError):
    """422 — a dog was found but the crop is unusable.

    ``reason`` is ``too_small`` or ``too_blurry`` and rides in ``detail`` so the
    app can pick a targeted retake tip.
    """

    code = "LOW_QUALITY"
    http_status = 422

    def __init__(self, reason: str, message: str | None = None) -> None:
        super().__init__(message or f"Image too low quality: {reason}", detail={"reason": reason})


class RateLimited(ServiceError):
    """429 — the per-user request budget is exhausted."""

    code = "RATE_LIMITED"
    http_status = 429


class WarmingUp(ServiceError):
    """503 — models/index are still loading (cold start)."""

    code = "WARMING_UP"
    http_status = 503


class Internal(ServiceError):
    """500 — an unexpected server-side failure."""

    code = "INTERNAL"
    http_status = 500


def _request_id(request: Request) -> str:
    """The per-request id set by the logging middleware (empty if unset)."""
    return getattr(request.state, "request_id", "")


def _envelope(
    code: str, message: str, *, detail: dict[str, Any] | None = None
) -> dict[str, Any]:
    error: dict[str, Any] = {"code": code, "message": message}
    if detail:
        error["detail"] = detail
    return {"error": error}


def _error_response(
    request: Request,
    status_code: int,
    code: str,
    message: str,
    *,
    detail: dict[str, Any] | None = None,
) -> JSONResponse:
    """Build an envelope response, echoing the request id for correlation.

    The catch-all runs above the logging middleware, so the handlers — not the
    middleware — are what carry ``X-Request-Id`` onto error responses."""
    request_id = _request_id(request)
    headers = {"X-Request-Id": request_id} if request_id else None
    return JSONResponse(
        status_code=status_code,
        content=_envelope(code, message, detail=detail),
        headers=headers,
    )


async def _handle_service_error(request: Request, exc: ServiceError) -> JSONResponse:
    return _error_response(request, exc.http_status, exc.code, exc.message, detail=exc.detail)


async def _handle_validation_error(
    request: Request, exc: RequestValidationError
) -> JSONResponse:
    """Malformed request body/upload → 400 ``INVALID_IMAGE`` envelope.

    FastAPI's default validation response is a 422 with its own ``{detail: […]}``
    shape, which would both collide with the pipeline's 422 codes and break the
    "every non-2xx is the envelope" rule. The app is the sole client and never
    sends a malformed request, so this path is a client-bug guard, not a user
    experience; ``INVALID_IMAGE`` is the only closed-vocab 4xx that fits the
    dominant case (a bad ``/v1/analyze`` upload).
    """
    return _error_response(request, 400, "INVALID_IMAGE", "Request could not be read.")


async def _handle_http_exception(
    request: Request, exc: StarletteHTTPException
) -> JSONResponse:
    """Framework HTTP errors (e.g. 404 on an unknown route) → envelope shape."""
    code = "NOT_FOUND" if exc.status_code == 404 else "INTERNAL"
    message = exc.detail if isinstance(exc.detail, str) else "Request failed."
    return _error_response(request, exc.status_code, code, message)


async def _handle_unexpected(request: Request, exc: Exception) -> JSONResponse:
    """Catch-all: log the traceback with the request id, return 500 INTERNAL.

    An unclassified exception is a bug — it is logged at ERROR with the
    traceback and never shown to the client (docs/04-engineering/
    errors-and-logging.md)."""
    request_id = _request_id(request)
    logger.error(
        "unhandled exception",
        exc_info=exc,
        extra={"json_fields": {"requestId": request_id, "route": request.url.path}},
    )
    return _error_response(
        request, 500, "INTERNAL", "Something went wrong. Please try again."
    )


def register_error_handlers(app: FastAPI) -> None:
    """Wire every exception class to its envelope renderer."""
    app.add_exception_handler(ServiceError, _handle_service_error)  # type: ignore[arg-type]
    app.add_exception_handler(RequestValidationError, _handle_validation_error)  # type: ignore[arg-type]
    app.add_exception_handler(StarletteHTTPException, _handle_http_exception)  # type: ignore[arg-type]
    app.add_exception_handler(Exception, _handle_unexpected)
