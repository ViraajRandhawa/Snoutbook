"""Contract + auth tests for the index endpoints against the stub."""

from __future__ import annotations

from app.config import Settings
from tests.conftest import build_client

_PATH = "/v1/dogs/dog123/photos/photoA/index"


def test_index_post_returns_contract_shape(client) -> None:
    response = client.post(_PATH, json={"storagePath": "dogs/dog123/photos/photoA.jpg"})

    assert response.status_code == 200
    body = response.json()
    assert body["indexed"] is True
    assert body["breedWritten"] is True
    assert set(body["quality"]) == {"dogConfidence", "bboxArea", "sharpness"}


def test_index_delete_returns_removed(client) -> None:
    response = client.delete(_PATH)

    assert response.status_code == 200
    assert response.json() == {"removed": True}


def test_index_requires_token_when_auth_enabled() -> None:
    client = build_client(Settings(auth_enabled=True))

    response = client.post(_PATH, json={"storagePath": "dogs/dog123/photos/photoA.jpg"})

    assert response.status_code == 401
    assert response.json()["error"]["code"] == "UNAUTHENTICATED"


def test_index_rejects_missing_storage_path(client) -> None:
    # Missing required body field -> validation -> INVALID_IMAGE envelope (4xx).
    response = client.post(_PATH, json={})

    assert response.status_code == 400
    assert response.json()["error"]["code"] == "INVALID_IMAGE"
