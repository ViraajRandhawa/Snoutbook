"""F007-T2/T7 — POST /v1/analyze: contract shape, validation, auth, warm-up."""

from collections.abc import Callable

from fastapi.testclient import TestClient

from tests.conftest import VALID_JPEG


def _post_image(client: TestClient, data: bytes, content_type: str = "image/jpeg"):
    return client.post("/v1/analyze", files={"image": ("d.jpg", data, content_type)})


def test_analyze_returns_spec_shaped_stub(client: TestClient) -> None:
    resp = _post_image(client, VALID_JPEG)
    assert resp.status_code == 200
    body = resp.json()

    # Detection block (camelCase quality keys).
    assert body["detection"]["found"] is True
    assert len(body["detection"]["bbox"]) == 4
    assert set(body["detection"]["quality"]) == {"dogConfidence", "bboxArea", "sharpness"}

    # Breed block — present in the stub, indieOrMix + modelId carried through.
    assert body["breed"]["indieOrMix"] is True
    assert body["breed"]["modelId"] == "breed-test"
    assert body["breed"]["top"][0]["label"] == "indie"

    # Match block — honest empty-index verdict.
    assert body["match"]["band"] == "low"
    assert body["match"]["candidates"] == []

    assert body["pipelineVersion"] == "test-1"


def test_analyze_requires_auth(make_client: Callable[..., TestClient]) -> None:
    client = make_client(auth_disabled=False)
    resp = _post_image(client, VALID_JPEG)
    assert resp.status_code == 401
    assert resp.json()["error"]["code"] == "UNAUTHENTICATED"


def test_empty_image_is_invalid(client: TestClient) -> None:
    resp = _post_image(client, b"")
    assert resp.status_code == 400
    assert resp.json()["error"]["code"] == "INVALID_IMAGE"


def test_non_image_content_type_is_invalid(client: TestClient) -> None:
    resp = _post_image(client, b"hello", content_type="text/plain")
    assert resp.status_code == 400
    assert resp.json()["error"]["code"] == "INVALID_IMAGE"


def test_oversized_image_is_invalid(client: TestClient) -> None:
    resp = _post_image(client, b"0" * (4 * 1024 * 1024 + 1))
    assert resp.status_code == 400
    assert resp.json()["error"]["code"] == "INVALID_IMAGE"


def test_missing_image_field_is_invalid(client: TestClient) -> None:
    # No multipart file at all → the validation handler → INVALID_IMAGE envelope.
    resp = client.post("/v1/analyze")
    assert resp.status_code == 400
    assert resp.json()["error"]["code"] == "INVALID_IMAGE"


def test_non_stub_mode_warms_up(make_client: Callable[..., TestClient]) -> None:
    # With the flag off and no real pipeline yet, the route fails honestly.
    client = make_client(stub_pipeline=False)
    resp = _post_image(client, VALID_JPEG)
    assert resp.status_code == 503
    assert resp.json()["error"]["code"] == "WARMING_UP"
