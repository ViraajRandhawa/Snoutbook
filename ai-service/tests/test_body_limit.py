"""H16: oversized bodies are refused while they arrive, and an image whose
header declares a huge canvas is refused before its pixels are decoded."""

from __future__ import annotations

import asyncio
from io import BytesIO

import pytest
from PIL import Image
from starlette.applications import Starlette
from starlette.requests import Request
from starlette.responses import JSONResponse
from starlette.routing import Route
from starlette.testclient import TestClient

from app.api.analyze import MAX_SCAN_IMAGE_BYTES
from app.body_limit import BodyLimit
from app.errors import InvalidImage
from app.pipeline.base import decode_image

LIMIT = 1000


def capped_app(**options) -> tuple[Starlette, list[int]]:
    """A route that reads the whole body and reports how much it got."""
    read: list[int] = []

    async def echo(request: Request) -> JSONResponse:
        body = await request.body()
        read.append(len(body))
        await asyncio.sleep(float(request.query_params.get("think", 0)))
        return JSONResponse({"size": len(body)})

    app = Starlette(routes=[Route("/echo", echo, methods=["POST"])])
    app.add_middleware(BodyLimit, limit_for=lambda path: LIMIT, **options)
    return app, read


def call(app, messages: list[tuple[float, dict]], query: str = "") -> tuple[int, list[int]]:
    """Drive the app directly: each body message after its delay (seconds)."""
    sent: list[dict] = []
    queue = list(messages)

    async def receive() -> dict:
        if not queue:
            await asyncio.sleep(3600)  # a client that stays connected
        delay, message = queue.pop(0)
        await asyncio.sleep(delay)
        return message

    async def send(message: dict) -> None:
        sent.append(message)

    scope = {
        "type": "http",
        "method": "POST",
        "path": "/echo",
        "headers": [],
        "query_string": query.encode(),
        "http_version": "1.1",
        "scheme": "http",
        "server": ("t", 80),
        "client": ("c", 1),
        "root_path": "",
    }
    asyncio.run(app(scope, receive, send))
    return sent[0]["status"], [m["status"] for m in sent if m["type"] == "http.response.start"]


def chunks(total: int, size: int = 100):
    sent = 0
    while sent < total:
        yield b"x" * min(size, total - sent)
        sent += size


def assert_too_large(response) -> None:
    assert response.status_code == 400
    error = response.json()["error"]
    assert error["code"] == "INVALID_IMAGE"
    assert error["detail"] == {"reason": "too_large"}


def test_a_body_under_the_cap_reaches_the_route() -> None:
    app, read = capped_app()
    response = TestClient(app).post("/echo", content=b"x" * LIMIT)
    assert response.json() == {"size": LIMIT}
    assert read == [LIMIT]


def test_a_declared_length_over_the_cap_is_refused_unread() -> None:
    app, read = capped_app()
    assert_too_large(TestClient(app).post("/echo", content=b"x" * (LIMIT + 1)))
    assert read == []


def test_a_streamed_body_without_a_length_is_cut_off_at_the_cap() -> None:
    app, read = capped_app()
    response = TestClient(app).post("/echo", content=chunks(50 * LIMIT))
    assert_too_large(response)
    assert read == []  # the route never got a whole body


def test_a_streamed_body_under_the_cap_still_works() -> None:
    app, read = capped_app()
    assert TestClient(app).post("/echo", content=chunks(LIMIT)).json() == {"size": LIMIT}


def test_the_service_caps_a_scan_at_one_photo(client) -> None:
    big = b"x" * (MAX_SCAN_IMAGE_BYTES + 128 * 1024)
    response = client.post("/v1/analyze", files={"image": ("dog.jpg", big, "image/jpeg")})
    assert_too_large(response)


def test_the_service_caps_a_photo_upload_at_the_bucket_limit(client) -> None:
    response = client.put("/v1/dogs/d1/photos/p1", content=chunks(2 * 1024 * 1024, 64 * 1024))
    assert_too_large(response)


def test_an_image_declaring_a_huge_canvas_is_refused_before_decoding() -> None:
    buffer = BytesIO()
    Image.new("1", (8000, 8000)).save(buffer, "PNG")  # 64 MP in a few KB
    assert len(buffer.getvalue()) < 100_000
    with pytest.raises(InvalidImage):
        decode_image(buffer.getvalue())


def test_a_body_that_trickles_in_past_the_deadline_is_408() -> None:
    app, read = capped_app(deadline=0.2)
    part = {"type": "http.request", "body": b"x", "more_body": True}
    status, starts = call(app, [(0, part), (0.1, part), (0.3, part)])
    assert (status, starts, read) == (408, [408], [])


def test_the_deadline_is_for_the_body_not_the_work_after_it() -> None:
    app, read = capped_app(deadline=0.2)
    body = {"type": "http.request", "body": b"xy", "more_body": False}
    status, _ = call(app, [(0, body)], query="think=0.4")
    assert (status, read) == (200, [2])


def test_no_bearer_token_is_401_before_the_body_is_read() -> None:
    app, read = capped_app(require_bearer=True, open_paths=frozenset({"/open"}))
    client = TestClient(app)
    response = client.post("/echo", content=b"x")
    assert response.status_code == 401
    assert response.json()["error"]["code"] == "UNAUTHENTICATED"
    assert read == []
    ok = client.post("/echo", content=b"x", headers={"Authorization": "Bearer t"})
    assert ok.json() == {"size": 1}


def test_the_service_caps_json_routes_at_16_kb(client) -> None:
    response = client.post("/v1/meets", content=b"{" + b" " * 20_000 + b"}")
    assert_too_large(response)


def test_our_refusals_carry_a_request_id_and_the_app_keeps_it() -> None:
    # sb15's review of #123: the 401/400/408 had no X-Request-Id.
    from fastapi.testclient import TestClient

    from app.config import Settings
    from app.main import create_app

    client = TestClient(create_app(Settings(auth_enabled=True)))
    refused = client.post("/v1/meets", json={"dogId": "d"})
    assert refused.status_code == 401
    assert len(refused.headers["X-Request-Id"]) == 32
    ok = client.get("/v1/healthz")
    assert len(ok.headers["X-Request-Id"]) == 32
    assert ok.headers["X-Request-Id"] != refused.headers["X-Request-Id"]
