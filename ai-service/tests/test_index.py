"""F007-T2/T7 — the index endpoints: POST embed + DELETE remove."""

from collections.abc import Callable

from fastapi.testclient import TestClient

_URL = "/v1/dogs/abc123/photos/p1/index"
_GOOD_BODY = {"storagePath": "dogs/abc123/photos/p1.jpg"}


def test_index_post_returns_spec_shape(client: TestClient) -> None:
    resp = client.post(_URL, json=_GOOD_BODY)
    assert resp.status_code == 200
    body = resp.json()
    assert body["indexed"] is True
    assert body["breedWritten"] is True
    assert set(body["quality"]) == {"dogConfidence", "bboxArea", "sharpness"}


def test_index_delete_is_idempotent_200(client: TestClient) -> None:
    resp = client.delete(_URL)
    assert resp.status_code == 200
    assert resp.json() == {"removed": True}


def test_index_requires_auth(make_client: Callable[..., TestClient]) -> None:
    client = make_client(auth_disabled=False)
    assert client.post(_URL, json=_GOOD_BODY).status_code == 401
    assert client.delete(_URL).status_code == 401


def test_cross_dog_storage_path_rejected(client: TestClient) -> None:
    resp = client.post(_URL, json={"storagePath": "dogs/other/photos/p1.jpg"})
    assert resp.status_code == 400
    assert resp.json()["error"]["code"] == "INVALID_IMAGE"


def test_traversal_storage_path_rejected(client: TestClient) -> None:
    resp = client.post(_URL, json={"storagePath": "dogs/abc123/photos/../../secret.jpg"})
    assert resp.status_code == 400
    assert resp.json()["error"]["code"] == "INVALID_IMAGE"


def test_storage_path_needs_filename(client: TestClient) -> None:
    resp = client.post(_URL, json={"storagePath": "dogs/abc123/photos/"})
    assert resp.status_code == 400
    assert resp.json()["error"]["code"] == "INVALID_IMAGE"


def test_malformed_body_is_invalid(client: TestClient) -> None:
    resp = client.post(_URL, json={"wrong": "field"})
    assert resp.status_code == 400
    assert resp.json()["error"]["code"] == "INVALID_IMAGE"


def test_non_stub_mode_warms_up(make_client: Callable[..., TestClient]) -> None:
    client = make_client(stub_pipeline=False)
    resp = client.post(_URL, json=_GOOD_BODY)
    assert resp.status_code == 503
    assert resp.json()["error"]["code"] == "WARMING_UP"
