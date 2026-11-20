"""DELETE /v1/dogs/{dogId} — "Delete for good" (ADR-0030).

The route is a door to Admin SDK deletes that firestore.rules never sees, so
the ownership check is the whole story (the BUG-009 lesson): a stranger must
get the same 404 as a missing dog, and nothing may be touched before the check.
The erase routine itself is tested in deploy/modal/test_purge_deleted.py.
"""

from __future__ import annotations

from typing import Any

from fastapi.testclient import TestClient

from app.admin.dog_eraser import RecordingDogEraser
from app.admin.dog_purge import DogOutcome
from app.api.dogs import get_dog_eraser
from app.api.schemas import DeleteResponse
from app.config import Settings, get_settings
from app.deps import get_pipeline
from app.main import create_app

OWNER = "owner-uid"
STRANGER = "stranger-uid"


class FakePipeline:
    """Only what the route touches: who registered a dog, and the index."""

    def __init__(self, owners: dict[str, str]) -> None:
        self.owners = owners
        self.calls: list[tuple[str, ...]] = []

    def dog_registrant(self, dog_id: str) -> str | None:
        return self.owners.get(dog_id)

    def delete_photo(self, dog_id: str, photo_id: str) -> DeleteResponse:
        self.calls.append(("delete_photo", dog_id, photo_id))
        return DeleteResponse(removed=True)


class PipelineWithRemoveDog(FakePipeline):
    """The pipeline once Snoutbook 7's scan prior lands: one call drops every vector."""

    def remove_dog(self, dog_id: str) -> None:
        self.calls.append(("remove_dog", dog_id))


class HoldingEraser(RecordingDogEraser):
    def erase(self, dog_id: str) -> DogOutcome:
        super().erase(dog_id)
        return DogOutcome(dog_id, held_by_dog_report=True)


def client_as(uid: str, pipeline: Any, eraser: RecordingDogEraser) -> TestClient:
    app = create_app()
    app.dependency_overrides[get_settings] = lambda: Settings(dev_uid=uid)
    app.dependency_overrides[get_pipeline] = lambda: pipeline
    app.dependency_overrides[get_dog_eraser] = lambda: eraser
    return TestClient(app)


def test_the_owner_deletes_their_dog_and_its_vectors_go_first() -> None:
    pipeline = FakePipeline({"d1": OWNER})
    eraser = RecordingDogEraser({"d1": ["p1", "p2"]})

    response = client_as(OWNER, pipeline, eraser).delete("/v1/dogs/d1")

    assert response.status_code == 200
    assert response.json() == {"deleted": True, "heldForReview": False}
    assert pipeline.calls == [("delete_photo", "d1", "p1"), ("delete_photo", "d1", "p2")]
    assert eraser.erased == ["d1"]


def test_a_pipeline_with_remove_dog_drops_the_whole_dog_in_one_call() -> None:
    pipeline = PipelineWithRemoveDog({"d1": OWNER})
    eraser = RecordingDogEraser({"d1": ["p1", "p2"]})

    response = client_as(OWNER, pipeline, eraser).delete("/v1/dogs/d1")

    assert response.status_code == 200
    assert pipeline.calls == [("remove_dog", "d1")]
    assert eraser.erased == ["d1"]


def test_a_stranger_gets_404_and_nothing_is_touched() -> None:
    pipeline = PipelineWithRemoveDog({"d1": OWNER})
    eraser = RecordingDogEraser({"d1": ["p1"]})

    response = client_as(STRANGER, pipeline, eraser).delete("/v1/dogs/d1")

    assert response.status_code == 404
    assert response.json()["error"]["code"] == "NOT_FOUND"
    assert pipeline.calls == []
    assert eraser.erased == []


def test_a_missing_or_already_deleted_dog_is_the_same_404() -> None:
    # A tombstone keeps no registeredBy, so a second delete lands here too.
    pipeline = FakePipeline({})
    eraser = RecordingDogEraser()

    response = client_as(OWNER, pipeline, eraser).delete("/v1/dogs/gone")

    assert response.status_code == 404
    assert eraser.erased == []


def test_a_delete_held_by_an_open_report_still_succeeds_and_says_so() -> None:
    pipeline = FakePipeline({"d1": OWNER})
    eraser = HoldingEraser()

    response = client_as(OWNER, pipeline, eraser).delete("/v1/dogs/d1")

    assert response.status_code == 200
    assert response.json() == {"deleted": True, "heldForReview": True}


def test_sign_in_is_required() -> None:
    app = create_app()
    app.dependency_overrides[get_settings] = lambda: Settings(auth_enabled=True)
    response = TestClient(app).delete("/v1/dogs/d1")
    assert response.status_code == 401


def test_stub_mode_serves_the_route() -> None:
    # Stub mode has no Firestore: every dog belongs to the dev uid.
    response = TestClient(create_app()).delete("/v1/dogs/any")
    assert response.status_code == 200
    assert response.json()["deleted"] is True
