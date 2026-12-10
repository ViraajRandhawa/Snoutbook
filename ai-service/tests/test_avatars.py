"""Profile photos (sb31 item 5): through the same explicit-photo filter as dog
photos, but nothing is held for review: only a clean one is stored."""

from __future__ import annotations

import pytest
from fastapi.testclient import TestClient

from app.admin.photo_store import InMemoryPhotoStore
from app.main import create_app
from tests.conftest import make_jpeg
from tests.test_photo_safety import RED, YELLOW

URL = "/v1/me/avatar"


@pytest.fixture
def app_store() -> tuple[TestClient, InMemoryPhotoStore]:
    app = create_app()
    return TestClient(app), app.state.photo_store


def put(client: TestClient, data: bytes) -> object:
    return client.put(URL, content=data, headers={"content-type": "image/jpeg"})


def avatars(store: InMemoryPhotoStore) -> list[str]:
    return [name for bucket, name in store.objects if bucket == "avatars"]


def test_a_clean_photo_becomes_the_profile_photo(app_store) -> None:  # type: ignore[no-untyped-def]
    client, store = app_store
    r = put(client, make_jpeg())
    assert r.status_code == 200
    path = r.json()["avatarPath"]
    assert avatars(store) == [path] and path.endswith(".jpg")
    uid = path.split("/")[0]
    assert store.avatars[uid] == path and store.avatar_checks == [(uid, "ok")]


def test_a_new_one_replaces_the_old_under_a_new_name(app_store) -> None:  # type: ignore[no-untyped-def]
    client, store = app_store
    first = put(client, make_jpeg()).json()["avatarPath"]
    second = put(client, make_jpeg()).json()["avatarPath"]
    assert first != second and avatars(store) == [second]


@pytest.mark.parametrize("bad", [YELLOW, RED])
def test_borderline_or_explicit_is_refused_and_the_old_one_stays(app_store, bad: bytes) -> None:  # type: ignore[no-untyped-def]
    client, store = app_store
    kept = put(client, make_jpeg()).json()["avatarPath"]
    r = put(client, bad)
    assert r.status_code == 422 and r.json()["error"]["code"] == "PHOTO_NOT_ALLOWED"
    assert avatars(store) == [kept] and store.avatar_checks[-1][1] != "ok"


def test_remove_takes_it_away(app_store) -> None:  # type: ignore[no-untyped-def]
    client, store = app_store
    put(client, make_jpeg())
    assert client.delete(URL).status_code == 204
    assert avatars(store) == [] and store.avatars == {}
    assert client.delete(URL).status_code == 204  # nothing to remove is fine


@pytest.mark.parametrize(
    ("refuse", "status", "code"),
    [
        ("no-profile", 404, "NOT_FOUND"),
        ("daily-cap", 429, "RATE_LIMITED"),
        ("storage-cap", 503, "UPLOADS_UNAVAILABLE"),
    ],
)
def test_refusals_before_the_filter(app_store, refuse: str, status: int, code: str) -> None:  # type: ignore[no-untyped-def]
    client, store = app_store
    store.refuse = refuse
    r = put(client, make_jpeg())
    assert r.status_code == status and r.json()["error"]["code"] == code
    assert store.avatar_checks == []


def test_not_a_jpeg_or_too_large(app_store) -> None:  # type: ignore[no-untyped-def]
    client, _ = app_store
    assert put(client, b"not a photo").json()["error"]["code"] == "INVALID_IMAGE"
    assert put(client, b"x" * 204_801).json()["error"]["code"] == "INVALID_IMAGE"
