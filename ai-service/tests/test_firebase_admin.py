"""F007-T4 — the Firebase admin layer: pure path validation + faked-SDK shapes.

The SDK is faked (docs/04-engineering/testing-strategy.md#ai-service): these
prove the layer calls Storage/Firestore with the right paths and payloads,
without a live project — and prove nothing here imports the real
``firebase_admin`` at module load.
"""

import sys
from types import ModuleType, SimpleNamespace

import pytest

from app.errors import InvalidImage
from app.firebase import admin

# --- validate_storage_path (pure, no SDK) ------------------------------------


def test_valid_path_passes() -> None:
    admin.validate_storage_path("abc123", "dogs/abc123/photos/p1.jpg")


@pytest.mark.parametrize(
    "bad_path",
    [
        "dogs/other/photos/p1.jpg",  # cross-dog
        "dogs/abc123/photos/../../secret.jpg",  # traversal
        "dogs/abc123/photos/",  # no filename
        "/dogs/abc123/photos/p1.jpg",  # absolute
        "scans/abc123/p1.jpg",  # wrong root
    ],
)
def test_bad_paths_rejected(bad_path: str) -> None:
    with pytest.raises(InvalidImage):
        admin.validate_storage_path("abc123", bad_path)


# --- Faked SDK ---------------------------------------------------------------


class _FakeBlob:
    def __init__(self, data: bytes | None) -> None:
        self._data = data

    def exists(self) -> bool:
        return self._data is not None

    def download_as_bytes(self) -> bytes:
        assert self._data is not None
        return self._data


class _FakeDocRef:
    def __init__(self, store: dict, path: str) -> None:
        self.store = store
        self.path = path

    def collection(self, name: str) -> "_FakeCollectionRef":
        return _FakeCollectionRef(self.store, f"{self.path}/{name}")

    def set(self, data: dict, merge: bool = False) -> None:
        self.store["writes"].append({"path": self.path, "data": data, "merge": merge})


class _FakeCollectionRef:
    def __init__(self, store: dict, path: str) -> None:
        self.store = store
        self.path = path

    def document(self, doc_id: str) -> _FakeDocRef:
        return _FakeDocRef(self.store, f"{self.path}/{doc_id}")


class _FakeQuery:
    def __init__(self, snaps: list) -> None:
        self._snaps = snaps
        self.filters: list[tuple] = []

    def where(self, field: str, op: str, value: object) -> "_FakeQuery":
        self.filters.append((field, op, value))
        return self

    def stream(self):
        return iter(self._snaps)


def _snap(doc_id: str, dog_id: str, data: dict):
    reference = SimpleNamespace(parent=SimpleNamespace(parent=SimpleNamespace(id=dog_id)))
    return SimpleNamespace(id=doc_id, reference=reference, to_dict=lambda: data)


@pytest.fixture
def fake_sdk(monkeypatch: pytest.MonkeyPatch, reset_admin_app: None) -> dict:
    """Install a fake ``firebase_admin`` and return the shared capture store."""
    store: dict = {"writes": [], "blobs": {}, "cg_snaps": []}

    fa = ModuleType("firebase_admin")
    fa.initialize_app = lambda options=None: object()  # type: ignore[attr-defined]

    auth_mod = ModuleType("firebase_admin.auth")
    auth_mod.verify_id_token = lambda token: {"uid": f"uid-{token}"}  # type: ignore[attr-defined]

    firestore_mod = ModuleType("firebase_admin.firestore")
    firestore_mod.client = lambda: SimpleNamespace(  # type: ignore[attr-defined]
        collection=lambda name: _FakeCollectionRef(store, name),
        collection_group=lambda name: _FakeQuery(store["cg_snaps"]),
    )

    storage_mod = ModuleType("firebase_admin.storage")
    storage_mod.bucket = lambda: SimpleNamespace(  # type: ignore[attr-defined]
        blob=lambda path: _FakeBlob(store["blobs"].get(path))
    )

    fa.auth = auth_mod  # type: ignore[attr-defined]
    fa.firestore = firestore_mod  # type: ignore[attr-defined]
    fa.storage = storage_mod  # type: ignore[attr-defined]

    monkeypatch.setitem(sys.modules, "firebase_admin", fa)
    monkeypatch.setitem(sys.modules, "firebase_admin.auth", auth_mod)
    monkeypatch.setitem(sys.modules, "firebase_admin.firestore", firestore_mod)
    monkeypatch.setitem(sys.modules, "firebase_admin.storage", storage_mod)
    return store


def test_verify_id_token_returns_uid(fake_sdk: dict) -> None:
    assert admin.verify_id_token("t0k3n") == "uid-t0k3n"


def test_fetch_image_returns_bytes(fake_sdk: dict) -> None:
    fake_sdk["blobs"]["dogs/abc/photos/p1.jpg"] = b"jpegbytes"
    assert admin.fetch_image("dogs/abc/photos/p1.jpg") == b"jpegbytes"


def test_fetch_image_missing_object_is_not_found(fake_sdk: dict) -> None:
    from app.errors import NotFound

    with pytest.raises(NotFound):
        admin.fetch_image("dogs/abc/photos/missing.jpg")


def test_write_photo_index_fields_targets_photo_doc(fake_sdk: dict) -> None:
    from app.api.models import Quality

    admin.write_photo_index_fields(
        "abc",
        "p1",
        embedding=[0.1, 0.2, 0.3],
        embedding_model_id="emb-v1",
        quality=Quality(dog_confidence=0.9, bbox_area=0.3, sharpness=0.7),
    )
    write = fake_sdk["writes"][0]
    assert write["path"] == "dogs/abc/photos/p1"
    assert write["merge"] is True
    assert write["data"]["embeddingModelId"] == "emb-v1"
    assert write["data"]["embedding"] == [0.1, 0.2, 0.3]
    assert write["data"]["quality"]["dogConfidence"] == 0.9


def test_write_breed_estimate_targets_dog_doc(fake_sdk: dict) -> None:
    admin.write_breed_estimate("abc", {"top": [], "indieOrMix": True})
    write = fake_sdk["writes"][0]
    assert write["path"] == "dogs/abc"
    assert write["data"]["breedEstimate"]["indieOrMix"] is True


def test_iter_indexed_photos_skips_embeddingless_and_maps_ids(fake_sdk: dict) -> None:
    fake_sdk["cg_snaps"] = [
        _snap("p1", "dogA", {"embedding": [0.1, 0.2], "embeddingModelId": "emb-v1"}),
        _snap("p2", "dogB", {"embeddingModelId": "emb-v1"}),  # no embedding → skipped
    ]
    photos = list(admin.iter_indexed_photos("emb-v1"))
    assert len(photos) == 1
    assert photos[0].dog_id == "dogA"
    assert photos[0].photo_id == "p1"
    assert photos[0].embedding == [0.1, 0.2]
