"""Contract + auth + error-envelope tests for POST /v1/analyze against the stub.

Proves the wire shape matches api-spec.md and that the error architecture behaves
(INVALID_IMAGE, UNAUTHENTICATED) without loading any model (F007-T7)."""

from __future__ import annotations

from app.config import Settings
from tests.conftest import build_client


def _post_image(client, data: bytes):
    return client.post("/v1/analyze", files={"image": ("dog.jpg", data, "image/jpeg")})


def test_analyze_returns_contract_shape(client, jpeg_bytes) -> None:
    response = _post_image(client, jpeg_bytes)

    assert response.status_code == 200
    body = response.json()
    assert body["detection"]["found"] is True
    assert set(body["detection"]["quality"]) == {"dogConfidence", "bboxArea", "sharpness"}
    assert body["match"]["band"] in {"high", "mid", "low"}
    assert "pipelineVersion" in body
    # camelCase alias present, not the snake_case field name.
    assert "indieOrMix" in body["breed"]


def test_analyze_rejects_unreadable_image(client) -> None:
    response = _post_image(client, b"this is not an image")

    assert response.status_code == 400
    assert response.json()["error"]["code"] == "INVALID_IMAGE"


def test_analyze_rejects_empty_upload(client) -> None:
    response = _post_image(client, b"")

    assert response.status_code == 400
    assert response.json()["error"]["code"] == "INVALID_IMAGE"


def test_analyze_requires_token_when_auth_enabled(jpeg_bytes) -> None:
    client = build_client(Settings(auth_enabled=True))

    response = _post_image(client, jpeg_bytes)

    assert response.status_code == 401
    assert response.json()["error"]["code"] == "UNAUTHENTICATED"


def test_analyze_sets_request_id_header(client, jpeg_bytes) -> None:
    response = _post_image(client, jpeg_bytes)

    assert response.headers.get("X-Request-Id")
