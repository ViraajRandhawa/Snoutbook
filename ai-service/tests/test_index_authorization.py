"""Authorization on the index routes (BUG-009) — the permanent regression tests.

These replace the two proofs-of-concept in `test_bughunt_poc.py`. The bug was an
S1 confirmed against the live service with a throwaway anonymous account: the
authenticated uid was bound purely to force the auth dependency to run, then
discarded, so *any* signed-in user could bind any Storage object to any dog,
de-index any dog, and — because `FirebaseAdminStore` uses the Admin SDK with
`set(merge=True)` — create Firestore documents around `firestore.rules` entirely.

Two layers are asserted here, on purpose. The route check is what stops the
live exploit; the pipeline's derived path is what stops the same class of bug
from returning through a different caller.
"""

from __future__ import annotations

from io import BytesIO

import numpy as np
import pytest
from fastapi.testclient import TestClient
from PIL import Image

from app.config import Settings, get_settings
from app.deps import get_pipeline
from app.errors import NotFound
from app.main import create_app

pytest.importorskip("faiss")

from app.admin.store import InMemoryAdminStore  # noqa: E402
from app.pipeline.base import canonical_storage_path  # noqa: E402
from app.pipeline.detection import RawDetection  # noqa: E402
from app.pipeline.real import RealPipeline  # noqa: E402
from app.search.index import VectorIndex  # noqa: E402

_DIM = 8
OWNER = "owner-uid"
ATTACKER = "attacker-uid"


def dog_jpeg(seed: int = 1) -> bytes:
    rng = np.random.default_rng(seed)
    array = rng.integers(0, 256, (160, 200, 3), dtype=np.uint8)
    buffer = BytesIO()
    Image.fromarray(array).save(buffer, format="JPEG", quality=92)
    return buffer.getvalue()


class FakeDetector:
    model_id = "fake-detector"

    def detect(self, image: Image.Image) -> list[RawDetection]:
        return [RawDetection(bbox=(0, 0, image.width, image.height), confidence=0.99)]


class FakeEmbedder:
    model_id = "fake-embedder"
    dim = _DIM

    def embed(self, crop: Image.Image) -> np.ndarray:
        return np.ones(_DIM, dtype="float32") / np.sqrt(_DIM)


class FakeBreed:
    model_id = "fake-breed"

    def raw_probs(self, crop: Image.Image) -> dict[int, float]:
        return {208: 1.0}


def build() -> tuple[RealPipeline, InMemoryAdminStore]:
    store = InMemoryAdminStore()
    store.dog_registrant["victim-dog"] = OWNER
    store.images[canonical_storage_path("victim-dog", "p1")] = dog_jpeg()
    settings = Settings()
    pipeline = RealPipeline(
        settings, FakeDetector(), FakeEmbedder(), FakeBreed(), VectorIndex(_DIM), store
    )
    return pipeline, store


def client_as(uid: str, pipeline: RealPipeline) -> TestClient:
    """A TestClient whose authenticated uid is `uid` (auth disabled, dev_uid set)."""
    app = create_app()
    app.dependency_overrides[get_settings] = lambda: Settings(dev_uid=uid)
    app.dependency_overrides[get_pipeline] = lambda: pipeline
    return TestClient(app)


# --- the route: ownership is required ------------------------------------


def test_a_stranger_cannot_index_someone_elses_dog() -> None:
    pipeline, _ = build()

    response = client_as(ATTACKER, pipeline).post(
        "/v1/dogs/victim-dog/photos/p1/index",
        json={"storagePath": "dogs/victim-dog/photos/p1.jpg"},
    )

    assert response.status_code == 404
    assert response.json()["error"]["code"] == "NOT_FOUND"


def test_a_stranger_cannot_deindex_someone_elses_dog() -> None:
    # The live probe got `200 {"removed": true}` here — identity denial for any
    # dog, by anyone with an account.
    pipeline, _ = build()

    response = client_as(ATTACKER, pipeline).delete("/v1/dogs/victim-dog/photos/p1/index")

    assert response.status_code == 404


def test_an_owner_cannot_deindex_another_dogs_photo_through_their_own_dog() -> None:
    # H15: the route checks the caller owns the dog in the path, so the photo
    # must belong to that dog too, or anyone with a dog could drop any photo.
    pipeline, store = build()
    store.dog_registrant["attacker-dog"] = ATTACKER
    client_as(OWNER, pipeline).post(
        "/v1/dogs/victim-dog/photos/p1/index",
        json={"storagePath": "dogs/victim-dog/photos/p1.jpg"},
    )
    assert pipeline._index.dog_of("p1") == "victim-dog"

    response = client_as(ATTACKER, pipeline).delete("/v1/dogs/attacker-dog/photos/p1/index")

    assert response.status_code == 200
    assert response.json() == {"removed": False}
    assert pipeline._index.dog_of("p1") == "victim-dog"

    response = client_as(OWNER, pipeline).delete("/v1/dogs/victim-dog/photos/p1/index")

    assert response.json() == {"removed": True}
    assert pipeline._index.dog_of("p1") is None


def test_the_registrant_can_index_their_own_dog() -> None:
    pipeline, store = build()

    response = client_as(OWNER, pipeline).post(
        "/v1/dogs/victim-dog/photos/p1/index",
        json={"storagePath": "dogs/victim-dog/photos/p1.jpg"},
    )

    assert response.status_code == 200
    assert response.json()["indexed"] is True
    assert "p1" in store.photos


def test_a_nonexistent_dog_is_a_404_not_a_created_document() -> None:
    # `set(merge=True)` creates, so without this the endpoint was a write
    # primitive into dogs/{anything} that firestore.rules never saw.
    pipeline, store = build()

    response = client_as(ATTACKER, pipeline).post(
        "/v1/dogs/dog-that-does-not-exist/photos/p1/index",
        json={"storagePath": "anything.jpg"},
    )

    assert response.status_code == 404
    assert store.photos == {}
    assert store.dog_breed == {}


def test_404_does_not_distinguish_missing_from_not_yours() -> None:
    """A 403 would confirm the dog exists, turning this into an id oracle."""
    pipeline, _ = build()
    attacker = client_as(ATTACKER, pipeline)

    exists_not_yours = attacker.post(
        "/v1/dogs/victim-dog/photos/p1/index", json={"storagePath": "x"}
    )
    does_not_exist = attacker.post(
        "/v1/dogs/no-such-dog/photos/p1/index", json={"storagePath": "x"}
    )

    assert exists_not_yours.status_code == does_not_exist.status_code == 404
    assert exists_not_yours.json() == does_not_exist.json()


# --- the pipeline: there is no path parameter to abuse --------------------


def test_the_storage_path_is_derived_and_a_supplied_one_is_ignored() -> None:
    """The poisoning PoC's core move — pointing the indexer at another dog's
    object — has no parameter left to travel through."""
    pipeline, store = build()
    store.dog_registrant["attacker-dog"] = ATTACKER
    # The attacker's own dog has no object of its own at its canonical path.

    response = client_as(ATTACKER, pipeline).post(
        "/v1/dogs/attacker-dog/photos/poison/index",
        json={"storagePath": canonical_storage_path("victim-dog", "p1")},
    )

    # Authorized (it is their dog) but there is nothing at *their* canonical
    # path, so it 404s at the fetch rather than embedding the victim's photo.
    assert response.status_code == 404
    assert store.photos == {}


def test_pipeline_refuses_a_dog_that_does_not_exist_even_off_route() -> None:
    pipeline, store = build()
    store.images[canonical_storage_path("ghost", "p1")] = dog_jpeg()

    with pytest.raises(NotFound):
        pipeline.index_photo("ghost", "p1")

    assert store.photos == {}
