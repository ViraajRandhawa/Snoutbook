"""Structured JSON logging to stdout — Cloud Run forwards it to Cloud Logging.

One summary line per request is the calibration dataset in disguise
(docs/04-engineering/errors-and-logging.md#ai-service-logging): the M3 threshold
work consumes ``band`` / ``topScore`` / ``margin``. ``severity`` is the field
Cloud Logging reads for level. Image content is NEVER logged; ``uid`` is (needed
for rate-limit forensics).
"""

from __future__ import annotations

import json
import logging
import sys
import time
from typing import Any

# Python levelname -> Cloud Logging severity.
_SEVERITY = {
    "DEBUG": "DEBUG",
    "INFO": "INFO",
    "WARNING": "WARNING",
    "ERROR": "ERROR",
    "CRITICAL": "CRITICAL",
}

# LogRecord attributes that are not caller-supplied "extra" fields.
_RESERVED = set(logging.LogRecord("", 0, "", 0, "", (), None).__dict__) | {
    "message",
    "asctime",
    "taskName",
}


class JsonFormatter(logging.Formatter):
    """Render each record as a single JSON object with a ``severity`` field."""

    def format(self, record: logging.LogRecord) -> str:
        payload: dict[str, Any] = {
            "severity": _SEVERITY.get(record.levelname, record.levelname),
            "message": record.getMessage(),
        }
        # Merge structured extras (requestId, route, stages, band, ...).
        for key, value in record.__dict__.items():
            if key not in _RESERVED and not key.startswith("_"):
                payload[key] = value
        if record.exc_info:
            payload["traceback"] = self.formatException(record.exc_info)
        return json.dumps(payload, default=str)


def setup_logging(env: str) -> None:
    """Configure the service's loggers once. DEBUG in dev, INFO in prod.

    ``pawid`` is the request log; ``app`` is every module that logs under its
    own name (``logging.getLogger(__name__)``: the Supabase store, eraser,
    upkeep, push...). Without a handler of its own, ``app`` fell through to
    Python's last-resort handler, which drops everything below WARNING
    (Duet L35).
    """
    handler = logging.StreamHandler(sys.stdout)
    handler.setFormatter(JsonFormatter())
    for name in ("pawid", "app"):
        logger = logging.getLogger(name)
        logger.setLevel(logging.DEBUG if env == "dev" else logging.INFO)
        logger.handlers.clear()
        logger.addHandler(handler)
        logger.propagate = False


class StageTimer:
    """Accumulate per-stage elapsed milliseconds for the request summary line.

    Usage:
        timer = StageTimer()
        with timer("detect"):
            ...
        timer.stages  # -> {"detect": 380, ...}
    """

    def __init__(self) -> None:
        self.stages: dict[str, int] = {}
        self._start = time.perf_counter()

    def __call__(self, name: str) -> _StageSpan:
        return _StageSpan(self, name)

    @property
    def elapsed_ms(self) -> int:
        return int((time.perf_counter() - self._start) * 1000)


class _StageSpan:
    def __init__(self, timer: StageTimer, name: str) -> None:
        self._timer = timer
        self._name = name

    def __enter__(self) -> None:
        self._t0 = time.perf_counter()

    def __exit__(self, *_exc: object) -> None:
        self._timer.stages[self._name] = int((time.perf_counter() - self._t0) * 1000)


def log_request_summary(**fields: Any) -> None:  # noqa: ANN401 — arbitrary structured fields
    """Emit the one-line-per-request structured summary at INFO."""
    logging.getLogger("pawid").info("request", extra=fields)
