"""H16: oversized bodies are refused while they arrive, and an image whose
header declares a huge canvas is refused before its pixels are decoded."""

from __future__ import annotations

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


def capped_app() -> tuple[Starlette, list[int]]:
    """A route that reads the whole body and reports how much it got."""
    read: list[int] = []

    async def echo(request: Request) -> JSONResponse:
        body = await request.body()
        read.append(len(body))
        return JSONResponse({"size": len(body)})

    app = Starlette(routes=[Route("/echo", echo, methods=["POST"])])
    app.add_middleware(BodyLimit, limit_for=lambda path: LIMIT)
    return app, read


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


def test_the_service_caps_other_routes_at_a_megabyte(client) -> None:
    response = client.put("/v1/dogs/d1/photos/p1", content=chunks(2 * 1024 * 1024, 64 * 1024))
    assert_too_large(response)


def test_an_image_declaring_a_huge_canvas_is_refused_before_decoding() -> None:
    buffer = BytesIO()
    Image.new("1", (8000, 8000)).save(buffer, "PNG")  # 64 MP in a few KB
    assert len(buffer.getvalue()) < 100_000
    with pytest.raises(InvalidImage):
        decode_image(buffer.getvalue())
