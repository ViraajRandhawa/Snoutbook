"""Draft photos (ADR-0045) are never read or indexed by the AI service.

A registration sends its photos before the dog exists, marked ``draft``. Until
Register clears the mark they are not the dog's photos, and one nobody
registers is deleted after a day: never an index entry, never training data.
"""

from __future__ import annotations

import base64
import sys
import types
from typing import Any

import pytest

from app.admin.firebase import FirebaseAdminStore
from app.errors import NotFound

JPEG = b"\xff\xd8\xff-picture"


class _Snap:
    def __init__(self, path: str, data: dict[str, Any] | None) -> None:
        self.id = path.rsplit("/", 1)[-1]
        self.exists = data is not None
        self._data = data
        parts = path.split("/")
        self.reference = types.SimpleNamespace(
            parent=types.SimpleNamespace(parent=types.SimpleNamespace(id=parts[1]))
        )

    def to_dict(self) -> dict[str, Any] | None:
        return dict(self._data) if self._data is not None else None


class _Ref:
    def __init__(self, db: _DB, path: str) -> None:
        self._db, self._path = db, path

    def collection(self, name: str) -> _Ref:
        return _Ref(self._db, f"{self._path}/{name}")

    def document(self, doc_id: str) -> _Ref:
        return _Ref(self._db, f"{self._path}/{doc_id}")

    def get(self) -> _Snap:
        return _Snap(self._path, self._db.docs.get(self._path))


class _DB:
    def __init__(self, docs: dict[str, dict[str, Any]]) -> None:
        self.docs = docs

    def collection(self, name: str) -> _Ref:
        return _Ref(self, name)

    def collection_group(self, name: str) -> Any:
        snaps = [_Snap(p, d) for p, d in sorted(self.docs.items()) if p.split("/")[-2] == name]
        return types.SimpleNamespace(where=lambda **_: types.SimpleNamespace(stream=lambda: snaps))


class _NoBucket:
    def blob(self, path: str) -> Any:
        raise AssertionError(f"the bucket is 403 and must not be asked for {path}")


def _store(docs: dict[str, dict[str, Any]]) -> FirebaseAdminStore:
    store = FirebaseAdminStore.__new__(FirebaseAdminStore)  # no Admin SDK here
    store._db = _DB(docs)  # type: ignore[attr-defined]
    store._bucket = _NoBucket()  # type: ignore[attr-defined]
    return store


def _photo(**extra: Any) -> dict[str, Any]:
    return {
        "type": "body",
        "uploadedBy": "u1",
        "inlineData": base64.b64encode(JPEG).decode(),
        **extra,
    }


@pytest.fixture(autouse=True)
def _field_filter(monkeypatch: pytest.MonkeyPatch) -> None:
    """``iter_indexable_photos`` imports the SDK's FieldFilter; the fake query ignores it."""
    if "google.cloud.firestore_v1" in sys.modules:
        return
    fake = types.ModuleType("google.cloud.firestore_v1")
    fake.FieldFilter = lambda *a, **k: None  # type: ignore[attr-defined]
    monkeypatch.setitem(sys.modules, "google.cloud.firestore_v1", fake)


def test_a_registered_photo_is_read_inline() -> None:
    store = _store({"dogs/d1/photos/p1": _photo()})
    assert store.fetch_image("dogs/d1/photos/p1.jpg") == JPEG


def test_a_draft_is_not_found_and_the_bucket_is_never_asked() -> None:
    store = _store({"dogs/d1/photos/p1": _photo(draft=True)})
    with pytest.raises(NotFound):
        store.fetch_image("dogs/d1/photos/p1.jpg")


def test_the_backfill_skips_drafts() -> None:
    store = _store(
        {
            "dogs/d1/photos/kept": _photo(),
            "dogs/d1/photos/removed": _photo(draft=True),
            "dogs/never/photos/left": _photo(draft=True),
        }
    )
    found = list(store.iter_indexable_photos())
    assert [(dog, photo) for dog, photo, _ in found] == [("d1", "kept")]
    assert found[0][2] == JPEG
