"""DELETE /v1/dogs/{dogId}/photos/{photoId} — an owner removes one photo (sb26).

Like the dog delete, the route is a door to Admin SDK deletes that the rules
never see, so the ownership check comes first and a stranger gets the same 404
as a missing dog. Then the minimum and the key photo (``photo_to_delete``),
and only once those pass does the vector leave search.
"""

from __future__ import annotations

from datetime import UTC, datetime, timedelta
from typing import Any

import pytest
from fastapi.testclient import TestClient

from app.admin.photo_eraser import InMemoryPhotoEraser, PhotoRef, photo_to_delete
from app.api.dogs import get_photo_eraser
from app.api.schemas import DeleteResponse
from app.config import Settings, get_settings
from app.deps import get_pipeline
from app.errors import Conflict, NotFound
from app.main import create_app

OWNER = "owner-uid"
STRANGER = "stranger-uid"
T0 = datetime(2026, 12, 1, tzinfo=UTC)


def photo(photo_id: str, minutes: int, **kw: Any) -> PhotoRef:
    return PhotoRef(photo_id=photo_id, created_at=T0 + timedelta(minutes=minutes), **kw)


def three() -> list[PhotoRef]:
    return [photo("a", 0), photo("b", 1), photo("c", 2)]


# --- the rule ----------------------------------------------------------------


def test_a_photo_that_is_not_the_key_goes_when_enough_are_left() -> None:
    assert photo_to_delete(three(), "a", "b", 2).photo_id == "b"


def test_the_minimum_holds() -> None:
    with pytest.raises(Conflict) as err:
        photo_to_delete([photo("a", 0), photo("b", 1)], "a", "b", 2)
    assert err.value.status == 409
    assert err.value.detail == {"reason": "too_few_photos", "minimum": 2}


def test_the_key_photo_is_refused() -> None:
    with pytest.raises(Conflict) as err:
        photo_to_delete(three(), "b", "b", 2)
    assert err.value.detail == {"reason": "key_photo"}


def test_without_a_key_the_oldest_is_the_key() -> None:
    # Dogs from before key photos show their oldest photo first.
    with pytest.raises(Conflict):
        photo_to_delete(three(), None, "a", 2)
    with pytest.raises(Conflict):
        photo_to_delete(three(), "gone", "a", 2)
    assert photo_to_delete(three(), None, "c", 2).photo_id == "c"


def test_drafts_and_nose_photos_neither_count_nor_can_be_removed() -> None:
    photos = [
        photo("a", 0),
        photo("b", 1),
        photo("n", 2, type="nose"),
        photo("d", 3, draft=True),
    ]
    with pytest.raises(Conflict):  # two gallery photos: at the minimum
        photo_to_delete(photos, "a", "b", 2)
    for hidden in ("n", "d", "nope"):
        with pytest.raises(NotFound):
            photo_to_delete(photos, "a", hidden, 2)


def test_a_photo_without_a_timestamp_yet_counts_as_newest() -> None:
    photos = [PhotoRef("new", created_at=None), photo("old", 0), photo("mid", 1)]
    with pytest.raises(Conflict):
        photo_to_delete(photos, None, "old", 2)
    assert photo_to_delete(photos, None, "new", 2).photo_id == "new"


# --- the route ---------------------------------------------------------------


class FakePipeline:
    def __init__(self, owners: dict[str, str]) -> None:
        self.owners = owners
        self.calls: list[tuple[str, ...]] = []

    def dog_registrant(self, dog_id: str) -> str | None:
        return self.owners.get(dog_id)

    def delete_photo(self, dog_id: str, photo_id: str) -> DeleteResponse:
        self.calls.append(("delete_photo", dog_id, photo_id))
        return DeleteResponse(removed=True)


def client_as(uid: str, pipeline: FakePipeline, eraser: InMemoryPhotoEraser) -> TestClient:
    app = create_app()
    app.dependency_overrides[get_settings] = lambda: Settings(dev_uid=uid)
    app.dependency_overrides[get_pipeline] = lambda: pipeline
    app.dependency_overrides[get_photo_eraser] = lambda: eraser
    return TestClient(app)


def setup() -> tuple[FakePipeline, InMemoryPhotoEraser]:
    eraser = InMemoryPhotoEraser()
    eraser.add_dog("d1", three(), primary="a")
    return FakePipeline({"d1": OWNER}), eraser


def test_the_owner_removes_a_photo_and_its_vector_goes() -> None:
    pipeline, eraser = setup()

    response = client_as(OWNER, pipeline, eraser).delete("/v1/dogs/d1/photos/b")

    assert response.status_code == 200
    assert response.json() == {"removed": True}
    assert eraser.erased == [("d1", "b")]
    assert [p.photo_id for p in eraser.dogs["d1"][1]] == ["a", "c"]
    assert pipeline.calls == [("delete_photo", "d1", "b")]


def test_a_stranger_gets_404_and_nothing_is_touched() -> None:
    pipeline, eraser = setup()

    response = client_as(STRANGER, pipeline, eraser).delete("/v1/dogs/d1/photos/b")

    assert response.status_code == 404
    assert response.json()["error"]["code"] == "NOT_FOUND"
    assert eraser.erased == []
    assert pipeline.calls == []


def test_below_the_minimum_is_409_and_the_photo_still_matches() -> None:
    pipeline, eraser = setup()
    client = client_as(OWNER, pipeline, eraser)
    assert client.delete("/v1/dogs/d1/photos/c").status_code == 200

    response = client.delete("/v1/dogs/d1/photos/b")

    assert response.status_code == 409
    assert response.json()["error"]["code"] == "CONFLICT"
    assert response.json()["error"]["detail"]["reason"] == "too_few_photos"
    assert pipeline.calls == [("delete_photo", "d1", "c")]
    assert [p.photo_id for p in eraser.dogs["d1"][1]] == ["a", "b"]


def test_the_key_photo_is_409_and_kept() -> None:
    pipeline, eraser = setup()

    response = client_as(OWNER, pipeline, eraser).delete("/v1/dogs/d1/photos/a")

    assert response.status_code == 409
    assert response.json()["error"]["detail"]["reason"] == "key_photo"
    assert pipeline.calls == []


def test_a_photo_that_is_not_there_is_404() -> None:
    pipeline, eraser = setup()

    response = client_as(OWNER, pipeline, eraser).delete("/v1/dogs/d1/photos/zz")

    assert response.status_code == 404
    assert pipeline.calls == []


def test_the_minimum_comes_from_settings() -> None:
    pipeline, eraser = setup()
    app = create_app()
    app.dependency_overrides[get_settings] = lambda: Settings(dev_uid=OWNER, min_dog_photos=3)
    app.dependency_overrides[get_pipeline] = lambda: pipeline
    app.dependency_overrides[get_photo_eraser] = lambda: eraser

    response = TestClient(app).delete("/v1/dogs/d1/photos/b")

    assert response.status_code == 409


def test_sign_in_is_required() -> None:
    app = create_app()
    app.dependency_overrides[get_settings] = lambda: Settings(auth_enabled=True)
    assert TestClient(app).delete("/v1/dogs/d1/photos/b").status_code == 401


def test_the_per_uid_rate_limit_applies() -> None:
    pipeline, eraser = setup()
    app = create_app()
    app.dependency_overrides[get_settings] = lambda: Settings(dev_uid=OWNER)
    app.dependency_overrides[get_pipeline] = lambda: pipeline
    app.dependency_overrides[get_photo_eraser] = lambda: eraser
    from app.deps import RateLimiter

    app.state.rate_limiter = RateLimiter(limit=1)
    client = TestClient(app)
    assert client.delete("/v1/dogs/d1/photos/zz").status_code == 404
    assert client.delete("/v1/dogs/d1/photos/b").status_code == 429
    assert pipeline.calls == []


def test_stub_mode_serves_the_route() -> None:
    response = TestClient(create_app()).delete("/v1/dogs/any/photos/p1")
    assert response.status_code == 200
    assert response.json() == {"removed": True}
