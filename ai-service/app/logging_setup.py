"""Structured JSON logging — one summary line per request, to stdout.

Cloud Run ships stdout to Cloud Logging automatically, so the whole logging
strategy is "print a JSON object per line" (docs/04-engineering/
errors-and-logging.md#ai-service-logging). A record's ``json_fields`` extra is
merged into the emitted object, which is how routes attach the per-request
summary (stage timings, gate, band, top score, margin).

Never logged: image bytes, tokens, emails. ``uid`` is logged deliberately — it
is needed for rate-limit forensics.
"""

from __future__ import annotations

import json
import logging
import sys
import time
import uuid
from collections.abc import Awaitable, Callable
from typing import Any

from fastapi import FastAPI, Request, Response

# Python level name -> Cloud Logging severity.
_SEVERITY = {
    "DEBUG": "DEBUG",
    "INFO": "INFO",
    "WARNING": "WARNING",
    "ERROR": "ERROR",
    "CRITICAL": "CRITICAL",
}


class JsonFormatter(logging.Formatter):
    """Render each record as a single-line JSON object.

    ``severity`` (not ``level``) so Cloud Logging colours it correctly; the
    message rides as ``message``; anything a caller passes via
    ``extra={"json_fields": {...}}`` is merged at the top level.
    """

    def format(self, record: logging.LogRecord) -> str:
        payload: dict[str, Any] = {
            "severity": _SEVERITY.get(record.levelname, record.levelname),
            "message": record.getMessage(),
        }
        fields = getattr(record, "json_fields", None)
        if isinstance(fields, dict):
            payload.update(fields)
        if record.exc_info:
            payload["traceback"] = self.formatException(record.exc_info)
        return json.dumps(payload, default=str)


def configure_logging(env: str) -> None:
    """Install the JSON handler on the service logger.

    ``debug`` verbosity only in dev; prod stays at INFO so the summary lines are
    the signal (docs/04-engineering/errors-and-logging.md)."""
    handler = logging.StreamHandler(sys.stdout)
    handler.setFormatter(JsonFormatter())

    logger = logging.getLogger("pawid.ai")
    logger.handlers.clear()
    logger.addHandler(handler)
    logger.setLevel(logging.DEBUG if env == "dev" else logging.INFO)
    logger.propagate = False


def register_request_logging(app: FastAPI) -> None:
    """Middleware: assign a request id, time the request, log one summary line.

    Handlers enrich the summary by writing into ``request.state.log_extra``
    (the analyze route adds gate/band/topScore/margin/stages there). Unhandled
    exceptions are logged by the catch-all handler, not here — this line is the
    success/handled-4xx record."""
    logger = logging.getLogger("pawid.ai")

    @app.middleware("http")
    async def _log_requests(
        request: Request, call_next: Callable[[Request], Awaitable[Response]]
    ) -> Response:
        request.state.request_id = uuid.uuid4().hex
        request.state.log_extra = {}
        request.state.uid = None
        started = time.perf_counter()

        response = await call_next(request)

        elapsed_ms = round((time.perf_counter() - started) * 1000)
        summary: dict[str, Any] = {
            "requestId": request.state.request_id,
            "route": request.url.path,
            "method": request.method,
            "status": response.status_code,
            "uid": request.state.uid,
            "elapsedMs": elapsed_ms,
        }
        summary.update(request.state.log_extra)
        logger.info("request", extra={"json_fields": summary})
        response.headers["X-Request-Id"] = request.state.request_id
        return response
