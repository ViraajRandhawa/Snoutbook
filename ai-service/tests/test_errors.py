"""F007-T3 — the error architecture: every non-2xx is the envelope."""

import logging

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.errors import (
    Internal,
    InvalidImage,
    LowQuality,
    NoDogDetected,
    NotFound,
    RateLimited,
    ServiceError,
    Unauthenticated,
    WarmingUp,
    register_error_handlers,
)
from app.logging_setup import register_request_logging


def _error_app() -> FastAPI:
    app = FastAPI()
    register_error_handlers(app)
    register_request_logging(app)

    @app.get("/boom")
    def boom() -> None:
        raise RuntimeError("unexpected!")

    @app.get("/gate")
    def gate() -> None:
        raise LowQuality("too_blurry")

    return app


def test_unexpected_exception_becomes_internal_envelope(
    caplog: pytest.LogCaptureFixture,
) -> None:
    client = TestClient(_error_app(), raise_server_exceptions=False)
    with caplog.at_level(logging.ERROR, logger="pawid.ai"):
        resp = client.get("/boom")

    assert resp.status_code == 500
    assert resp.json() == {
        "error": {"code": "INTERNAL", "message": "Something went wrong. Please try again."}
    }
    # The bug is logged at ERROR with the request id — never shown to the client.
    assert any(rec.levelno == logging.ERROR for rec in caplog.records)
    assert "unexpected!" not in resp.text


def test_request_id_header_is_present() -> None:
    client = TestClient(_error_app(), raise_server_exceptions=False)
    resp = client.get("/boom")
    assert resp.headers.get("X-Request-Id")


def test_typed_error_carries_detail() -> None:
    client = TestClient(_error_app(), raise_server_exceptions=False)
    resp = client.get("/gate")
    assert resp.status_code == 422
    body = resp.json()["error"]
    assert body["code"] == "LOW_QUALITY"
    assert body["detail"] == {"reason": "too_blurry"}


def test_unknown_route_is_not_found_envelope(client: TestClient) -> None:
    resp = client.get("/v1/does-not-exist")
    assert resp.status_code == 404
    assert resp.json()["error"]["code"] == "NOT_FOUND"


@pytest.mark.parametrize(
    ("exc", "code", "status"),
    [
        (InvalidImage("x"), "INVALID_IMAGE", 400),
        (Unauthenticated("x"), "UNAUTHENTICATED", 401),
        (NotFound("x"), "NOT_FOUND", 404),
        (NoDogDetected("x"), "NO_DOG_DETECTED", 422),
        (RateLimited("x"), "RATE_LIMITED", 429),
        (WarmingUp("x"), "WARMING_UP", 503),
        (Internal("x"), "INTERNAL", 500),
    ],
)
def test_error_classes_map_to_codes(exc: ServiceError, code: str, status: int) -> None:
    assert exc.code == code
    assert exc.http_status == status
