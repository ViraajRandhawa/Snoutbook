"""Contract + limit tests for POST /v1/breed against the stub (F-009 registration path).

Wire shape per api-spec.md, and the request-level limits the route owns: at
least one photo, at most ``breed_max_photos``, nothing empty or oversized. No
model is loaded here — the aggregation behaviour itself is exercised against the
real classifier stack in test_breed_aggregation.py.
"""

from __future__ import annotations

from app.config import Settings
from tests.conftest import build_client, make_jpeg


def _post(client, count: int = 1):
    return client.post(
        "/v1/breed",
        files=[("images", (f"dog{i}.jpg", make_jpeg(), "image/jpeg")) for i in range(count)],
    )


def test_breed_returns_contract_shape(client) -> None:
    response = _post(client, 3)

    assert response.status_code == 200
    body = response.json()
    assert body["photosUsed"] == 3
    assert body["photosRejected"] == 0
    assert "pipelineVersion" in body
    # camelCase alias, and only display-space labels ever reach a client (AC5).
    assert "indieOrMix" in body["breed"]
    assert body["breed"]["top"][0]["label"] == "indie"


def test_breed_accepts_a_single_photo(client) -> None:
    response = _post(client, 1)

    assert response.status_code == 200
    assert response.json()["photosUsed"] == 1


def test_breed_rejects_no_photos_at_all(client) -> None:
    response = client.post("/v1/breed", files=[])

    # FastAPI's own validation fires before the route body — either way the
    # client sees one honest INVALID_IMAGE envelope, never a 422 schema dump.
    assert response.status_code == 400
    assert response.json()["error"]["code"] == "INVALID_IMAGE"


def test_breed_caps_the_number_of_photos(client) -> None:
    response = _post(client, Settings().breed_max_photos + 1)

    assert response.status_code == 400
    assert response.json()["error"]["code"] == "INVALID_IMAGE"


def test_breed_rejects_an_unreadable_photo(client) -> None:
    response = client.post(
        "/v1/breed",
        files=[("images", ("dog.jpg", b"not an image", "image/jpeg"))],
    )

    assert response.status_code == 400
    assert response.json()["error"]["code"] == "INVALID_IMAGE"


def test_breed_requires_token_when_auth_enabled() -> None:
    client = build_client(Settings(auth_enabled=True))

    response = _post(client, 1)

    assert response.status_code == 401
    assert response.json()["error"]["code"] == "UNAUTHENTICATED"
