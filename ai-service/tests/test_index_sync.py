"""ADR-0032: the Firestore listener keeps the in-memory gallery in step, and
the TTL rebuild stays the safety net. No Firestore SDK: the store's
``watch_index`` is faked and the pipeline is driven with change records."""

from __future__ import annotations

from types import SimpleNamespace
from typing import Any

from app.admin.firebase import _dog_change, _photo_change, _snapshot_callback
from app.admin.store import InMemoryAdminStore
from app.config import Settings
from app.pipeline.ranking import DogMeta
from app.pipeline.real import RealPipeline
from app.search.index import VectorIndex
from app.search.sync import DogChange, PhotoChange, SyncStats
from tests.test_pipeline_integration import FakeBreed, FakeDetector, FakeEmbedder

_DIM = FakeEmbedder.dim


class FakeWatch:
    def __init__(self) -> None:
        self.closed = False

    def alive(self) -> bool:
        return not self.closed

    def close(self) -> None:
        self.closed = True


class WatchingStore(InMemoryAdminStore):
    def __init__(self) -> None:
        super().__init__()
        self.watches: list[FakeWatch] = []
        self.full_reads = 0

    def watch_index(
        self,
        model_id: str,
        *,
        on_photos: Any,
        on_dogs: Any,
        stats: Any,
        on_confirmations: Any = None,
        on_pinned_pets: Any = None,
    ) -> FakeWatch:
        self.on_pinned_pets = on_pinned_pets
        watch = FakeWatch()
        self.watches.append(watch)
        return watch

    def iter_dog_meta(self) -> Any:
        self.full_reads += 1
        return super().iter_dog_meta()


def _vec(i: int) -> list[float]:
    v = [0.0] * _DIM
    v[i] = 1.0
    return v


def _pipeline(store: InMemoryAdminStore, **overrides: Any) -> RealPipeline:
    settings = Settings(stub_pipeline=False, index_listen=True, **overrides)
    return RealPipeline(
        settings, FakeDetector(), FakeEmbedder(), FakeBreed(), VectorIndex(_DIM), store
    )


def test_photo_of_active_dog_goes_into_search() -> None:
    p = _pipeline(WatchingStore())
    p.apply_dog_changes([DogChange("d1", DogMeta())])
    p.apply_photo_changes([PhotoChange("p1", "d1", _vec(0))])
    assert p.index_size == 1
    p.apply_photo_changes([PhotoChange("p1", "d1", None)])
    assert p.index_size == 0


def test_photo_before_its_dog_waits_then_joins() -> None:
    p = _pipeline(WatchingStore())
    p.apply_photo_changes([PhotoChange("p1", "d1", _vec(0))])
    assert p.index_size == 0  # no dog document yet: not a match candidate
    p.apply_dog_changes([DogChange("d1", DogMeta())])
    assert p.index_size == 1


def test_archive_and_restore_need_no_reread() -> None:
    p = _pipeline(WatchingStore())
    p.apply_dog_changes([DogChange("d1", DogMeta()), DogChange("d2", DogMeta())])
    p.apply_photo_changes(
        [
            PhotoChange("p1", "d1", _vec(0)),
            PhotoChange("p2", "d1", _vec(1)),
            PhotoChange("p3", "d2", _vec(2)),
        ]
    )
    assert p.index_size == 3
    p.apply_dog_changes([DogChange("d1", DogMeta(active=False))])
    assert p.index_size == 1
    p.apply_dog_changes([DogChange("d1", DogMeta())])
    assert p.index_size == 3
    p.apply_dog_changes([DogChange("d2", None)])  # deleted
    assert p.index_size == 2


def test_new_photo_of_archived_dog_stays_out() -> None:
    p = _pipeline(WatchingStore())
    p.apply_dog_changes([DogChange("d1", DogMeta(active=False))])
    p.apply_photo_changes([PhotoChange("p1", "d1", _vec(0))])
    assert p.index_size == 0


def test_listening_uses_the_long_safety_net_ttl() -> None:
    store = WatchingStore()
    p = _pipeline(store, index_ttl_seconds=120)
    p.rebuild_index()
    assert p.start_listening()
    p._index_built_at -= 1000  # older than the 120 s TTL
    reads = store.full_reads
    p._reconcile_index()
    assert store.full_reads == reads  # listener alive: no full read on a scan
    assert p.sync.listen_starts == 1


def test_listening_safety_net_rebuild_runs_off_the_scan_path() -> None:
    store = WatchingStore()
    p = _pipeline(store, index_listen_ttl_seconds=60)
    p.rebuild_index()
    assert p.start_listening()
    store.write_photo_embedding(
        "d1",
        "p1",
        embedding=_vec(0),
        embedding_model_id=FakeEmbedder.model_id,
        quality=None,  # type: ignore[arg-type]
    )
    p._index_built_at -= 1000  # past the safety-net TTL
    reads = store.full_reads
    p._reconcile_index()  # returns at once; the rebuild is on its own thread
    assert p._refresh is not None
    p._refresh.join(5)
    assert store.full_reads == reads + 1
    assert p.index_size == 1
    p._reconcile_index()  # fresh again: nothing more
    assert store.full_reads == reads + 1


def test_a_change_during_a_rebuild_is_not_undone_by_it() -> None:
    class SlowStore(WatchingStore):
        during: Any = None

        def iter_active_embeddings(self, model_id: str) -> Any:
            rows = list(super().iter_active_embeddings(model_id))
            if self.during is not None:
                self.during()  # the listener, after this read and before the swap
            return rows

    store = SlowStore()
    p = _pipeline(store)
    p.apply_dog_changes([DogChange("old", DogMeta())])
    p.apply_photo_changes([PhotoChange("p-old", "old", _vec(0))])

    def during() -> None:
        p.apply_dog_changes([DogChange("new", DogMeta()), DogChange("old", None)])
        p.apply_photo_changes([PhotoChange("p-new", "new", _vec(1))])

    store.write_photo_embedding(
        "old",
        "p-old",
        embedding=_vec(0),
        embedding_model_id=FakeEmbedder.model_id,
        quality=None,  # type: ignore[arg-type]
    )
    store.during = during
    p.rebuild_index()
    assert p._index.dog_of("p-new") == "new"  # not missing until the next rebuild
    assert p._index.dog_of("p-old") is None  # and the deleted dog is not back


def test_a_scan_that_waited_for_a_rebuild_does_not_repeat_it() -> None:
    store = WatchingStore()
    p = _pipeline(store)
    p.rebuild_index()
    before = p._index_built_at
    p.rebuild_index()  # another scan's, finished meanwhile
    reads = store.full_reads
    p.rebuild_index(unless_newer_than=before)
    assert store.full_reads == reads


def test_failed_background_rebuild_retries_after_the_retry_interval() -> None:
    store = WatchingStore()
    p = _pipeline(store, index_listen_ttl_seconds=60, index_listen_retry_seconds=3600)
    p.rebuild_index()
    p.start_listening()

    def boom() -> Any:
        raise RuntimeError("firestore down")

    store.iter_dog_meta = boom  # type: ignore[method-assign]
    p._index_built_at -= 1000
    p._reconcile_index()
    assert p._refresh is not None
    first = p._refresh
    first.join(5)
    p._reconcile_index()  # inside the retry interval: no second thread
    assert p._refresh is first
    p._refresh_tried_at -= 3600
    p._reconcile_index()
    assert p._refresh is not first


def test_dead_listener_reopens_and_short_ttl_rebuilds() -> None:
    store = WatchingStore()
    p = _pipeline(store, index_ttl_seconds=120, index_listen_retry_seconds=0)
    p.rebuild_index()
    p.start_listening()
    store.watches[-1].closed = True  # the client gave up on an error
    assert not p.listening
    p._index_built_at -= 1000  # older than the 120 s TTL
    p._reconcile_index()
    assert len(store.watches) == 2 and p.listening
    assert p.sync.listen_starts == 2


def test_dead_listener_retry_is_rate_limited() -> None:
    store = WatchingStore()
    p = _pipeline(store, index_ttl_seconds=120, index_listen_retry_seconds=3600)
    p.rebuild_index()
    p.start_listening()
    store.watches[-1].closed = True
    p._index_built_at -= 1000  # older than the 120 s TTL
    reads = store.full_reads
    p._reconcile_index()
    assert len(store.watches) == 1  # not reopened yet
    assert store.full_reads == reads + 1  # short TTL rebuild in charge


def test_listen_off_or_unsupported_store_keeps_ttl() -> None:
    assert not _pipeline(InMemoryAdminStore()).start_listening()
    settings = Settings(stub_pipeline=False, index_listen=False)
    p = RealPipeline(
        settings, FakeDetector(), FakeEmbedder(), FakeBreed(), VectorIndex(_DIM), WatchingStore()
    )
    assert not p.start_listening()


def _fake_change(kind: str, doc_id: str, data: dict[str, Any], dog_id: str = "d1") -> Any:
    ref = SimpleNamespace(parent=SimpleNamespace(parent=SimpleNamespace(id=dog_id)))
    doc = SimpleNamespace(id=doc_id, reference=ref, to_dict=lambda: data)
    return SimpleNamespace(type=SimpleNamespace(name=kind), document=doc)


def test_firestore_changes_convert() -> None:
    assert _photo_change(_fake_change("ADDED", "p1", {"embedding": [1.0, 0.0]})) == PhotoChange(
        "p1", "d1", [1.0, 0.0]
    )
    assert _photo_change(_fake_change("REMOVED", "p1", {})).vector is None
    assert _dog_change(_fake_change("MODIFIED", "d1", {"status": "archived"})).meta == DogMeta(
        active=False
    )
    assert _dog_change(_fake_change("REMOVED", "d1", {})).meta is None


def test_snapshot_callback_counts_reads_and_survives_errors() -> None:
    stats = SyncStats()
    applied: list[Any] = []
    cb = _snapshot_callback("photos", _photo_change, applied.extend, stats)
    first = [_fake_change("ADDED", f"p{i}", {"embedding": [1.0]}) for i in range(3)]
    cb(first, first, None)
    cb([], [_fake_change("MODIFIED", "p0", {"embedding": [0.5]})], None)
    assert len(applied) == 4
    assert stats.full_reads == 1 and stats.docs_read == 4

    def boom(_: Any) -> None:
        raise RuntimeError("bad")

    cb2 = _snapshot_callback("dogs", _dog_change, boom, stats)
    cb2([], [_fake_change("ADDED", "d1", {})], None)  # logged, not raised
