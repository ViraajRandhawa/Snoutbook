"""ADR-0052: the server stores every dog photo after the explicit-photo filter.
Stub mode: StubNsfw reads mostly red as explicit, mostly yellow as borderline."""

from __future__ import annotations

import base64
import hashlib
from io import BytesIO

import pytest
from fastapi.testclient import TestClient
from PIL import Image

from app.admin.photo_store import InMemoryPhotoStore
from app.admin.supa.storage import BUCKET, HELD_BUCKET
from app.main import create_app
from app.pipeline.nsfw import build_nsfw, verdict
from tests.conftest import make_jpeg

URL = "/v1/dogs/d1/photos/p1"


def solid(colour: tuple[int, int, int], fmt: str = "JPEG") -> bytes:
    buf = BytesIO()
    Image.new("RGB", (64, 48), colour).save(buf, format=fmt)
    return buf.getvalue()


RED, YELLOW = solid((230, 20, 20)), solid((230, 220, 20))


@pytest.fixture
def app_store() -> tuple[TestClient, InMemoryPhotoStore]:
    app = create_app()
    store = app.state.photo_store
    return TestClient(app), store


def put(client: TestClient, data: bytes, url: str = URL) -> object:
    return client.put(url, content=data, headers={"content-type": "image/jpeg"})


def test_verdict_bands() -> None:
    assert verdict(0.24, 0.25, 0.85) == "ok"
    assert verdict(0.25, 0.25, 0.85) == "held"
    assert verdict(0.849, 0.25, 0.85) == "held"
    assert verdict(0.85, 0.25, 0.85) == "rejected"
    assert build_nsfw("none") is None and build_nsfw("nsfw-stub") is not None


def test_a_clean_photo_is_stored_in_the_public_bucket(app_store) -> None:  # type: ignore[no-untyped-def]
    client, store = app_store
    r = put(client, make_jpeg())
    assert r.status_code == 200 and r.json() == {"photoId": "p1", "held": False}
    assert (BUCKET, "d1/p1.jpg") in store.objects
    assert store.checks["p1"][2] == "ok"


def test_a_borderline_photo_is_held(app_store) -> None:  # type: ignore[no-untyped-def]
    client, store = app_store
    r = put(client, YELLOW)
    assert r.status_code == 200 and r.json()["held"] is True
    assert list(store.objects) == [(HELD_BUCKET, "d1/p1.jpg")]


def test_an_explicit_photo_is_refused_and_never_stored(app_store) -> None:  # type: ignore[no-untyped-def]
    client, store = app_store
    r = put(client, RED)
    assert r.status_code == 422
    assert r.json()["error"]["code"] == "PHOTO_NOT_ALLOWED"
    assert store.objects == {} and store.checks["p1"][2] == "rejected"


def test_a_retry_replaces_the_object_in_the_other_bucket(app_store) -> None:  # type: ignore[no-untyped-def]
    client, store = app_store
    put(client, YELLOW)
    assert put(client, make_jpeg()).json()["held"] is False
    assert list(store.objects) == [(BUCKET, "d1/p1.jpg")]


@pytest.mark.parametrize(
    ("refuse", "status", "code"),
    [
        ("not-your-dog", 404, "NOT_FOUND"),
        ("exists", 404, "NOT_FOUND"),
        ("daily-cap", 429, "RATE_LIMITED"),
        ("storage-cap", 503, "UPLOADS_UNAVAILABLE"),
    ],
)
def test_refusals_before_the_filter(app_store, refuse: str, status: int, code: str) -> None:  # type: ignore[no-untyped-def]
    client, store = app_store
    store.refuse = refuse
    r = put(client, make_jpeg())
    assert r.status_code == status and r.json()["error"]["code"] == code
    assert store.objects == {}


def test_not_a_jpeg_or_too_large(app_store) -> None:  # type: ignore[no-untyped-def]
    client, _ = app_store
    assert put(client, solid((1, 2, 3), "PNG")).json()["error"]["code"] == "INVALID_IMAGE"
    assert put(client, b"x" * 716801).json()["error"]["code"] == "INVALID_IMAGE"


def test_no_filter_no_uploads() -> None:
    app = create_app()
    app.state.nsfw = None
    r = put(TestClient(app), make_jpeg())
    assert r.status_code == 503 and r.json()["error"]["detail"]["reason"] == "no_filter"


def test_images_check_vouches_for_clean_inline_images(app_store) -> None:  # type: ignore[no-untyped-def]
    client, store = app_store
    hero = base64.b64encode(make_jpeg()).decode()
    thumb = base64.b64encode(solid((10, 120, 40))).decode()
    r = client.post("/v1/images/check", json={"images": [hero, thumb]})
    assert r.status_code == 200 and r.json() == {"ok": True}
    assert set(store.images) == {hashlib.sha256(t.encode()).hexdigest() for t in (hero, thumb)}


def test_images_check_refuses_a_png(app_store) -> None:  # type: ignore[no-untyped-def]
    # M39: a PNG's alpha can hide pixels from the filter; the app sends JPEG only.
    client, store = app_store
    png = base64.b64encode(solid((10, 120, 40), "PNG")).decode()
    r = client.post("/v1/images/check", json={"images": [png]})
    assert r.status_code == 400 and r.json()["error"]["code"] == "INVALID_IMAGE"
    assert store.images == {}


@pytest.mark.parametrize("bad", [RED, YELLOW])
def test_images_check_refuses_borderline_too(app_store, bad: bytes) -> None:  # type: ignore[no-untyped-def]
    client, store = app_store
    r = client.post("/v1/images/check", json={"images": [base64.b64encode(bad).decode()]})
    assert r.status_code == 422 and r.json()["error"]["code"] == "PHOTO_NOT_ALLOWED"
    assert store.images == {}


def test_images_check_rejects_garbage(app_store) -> None:  # type: ignore[no-untyped-def]
    client, _ = app_store
    for body in ({"images": ["not base64!"]}, {"images": []}, {"images": ["a", "b", "c"]}):
        assert client.post("/v1/images/check", json=body).status_code in (400, 422)


def test_a_stored_photo_has_no_gps(app_store) -> None:  # type: ignore[no-untyped-def]
    # L24: the app strips EXIF, the service strips it again for any other client.
    from tests.test_jpeg_only import with_gps

    client, store = app_store
    r = put(client, with_gps())
    assert r.status_code == 200, r.text
    (data,) = store.objects.values()
    assert b"PhoneMaker" not in data and data.startswith(b"\xff\xd8")
