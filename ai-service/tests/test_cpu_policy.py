"""ADR-0034: how much CPU a scan takes on berry, and that running breed and
embed side by side changes nothing about the answer."""

from __future__ import annotations

import json
import threading
from pathlib import Path

import numpy as np
import pytest
from PIL import Image

from app.admin.store import InMemoryAdminStore
from app.config import Settings
from app.cpu_policy import ScanCpu, ScanPlan, _read_viewers
from app.pipeline.client_detection import ClientDetection
from app.pipeline.real import RealPipeline
from app.search.index import VectorIndex
from tests.test_client_detection import CountingDetector, MassBreed, _client, _jpeg, _noise
from tests.test_pipeline_integration import _DIM, FakeEmbedder

BERRY = Settings(scan_threads=4, scan_threads_streaming=2, scan_parallel=True)


class Clock:
    def __init__(self) -> None:
        self.now = 0.0

    def __call__(self) -> float:
        return self.now


def test_off_by_default_leaves_torch_alone_and_reads_nothing() -> None:
    reads: list[int] = []

    def viewers() -> int:
        reads.append(1)
        return 3

    assert ScanCpu(Settings(), viewers=viewers).plan() == ScanPlan(0, False, False)
    assert reads == []


def test_nobody_streaming_gets_all_cores_and_parallel() -> None:
    assert ScanCpu(BERRY, viewers=lambda: 0).plan() == ScanPlan(4, True, False)


def test_streaming_falls_back_to_the_modest_settings() -> None:
    assert ScanCpu(BERRY, viewers=lambda: 1).plan() == ScanPlan(2, False, True)


def test_viewers_are_cached_for_the_configured_seconds() -> None:
    count = [0]
    clock = Clock()
    cpu = ScanCpu(BERRY, viewers=lambda: count[0], clock=clock)
    assert not cpu.streaming()
    count[0] = 1
    clock.now = 14.9
    assert not cpu.streaming()  # still the cached reading
    clock.now = 15.0
    assert cpu.streaming()


@pytest.mark.parametrize(
    ("content", "expected"),
    [
        ('{"viewers": 2, "players": 0}', 2),
        ('{"viewers": 0}', 0),
        ('{"players": 3}', 0),
        ('{"viewers": null}', 0),
        ("not json", 0),
        ("[1, 2]", 0),
        (None, 0),  # missing file: nobody streaming
    ],
)
def test_read_viewers(tmp_path: Path, content: str | None, expected: int) -> None:
    path = tmp_path / "status.json"
    if content is not None:
        path.write_text(content)
    assert _read_viewers(str(path)) == expected


def test_threads_are_set_in_every_thread_that_runs_a_model() -> None:
    calls: list[tuple[str, int]] = []
    cpu = ScanCpu(
        BERRY,
        viewers=lambda: 0,
        set_threads=lambda n: calls.append((threading.current_thread().name, n)),
    )
    pipeline = _pipeline(cpu)
    pipeline.analyze(_jpeg(_noise()), None, _client())
    names = {name for name, _ in calls}
    assert {n for _, n in calls} == {4}
    assert any(name.startswith("scan-side") for name in names)
    assert any(not name.startswith("scan-side") for name in names)


def test_threads_zero_never_calls_torch() -> None:
    calls: list[int] = []
    cpu = ScanCpu(Settings(), set_threads=calls.append)
    _pipeline(cpu).analyze(_jpeg(_noise()), None, _client())
    assert calls == []


def _pipeline(cpu: ScanCpu, breed: object | None = None) -> RealPipeline:
    store = InMemoryAdminStore()
    pipeline = RealPipeline(
        cpu._s,
        CountingDetector(),
        FakeEmbedder(),
        breed or MassBreed(0.95),
        VectorIndex(_DIM),
        store,  # type: ignore[arg-type]
        cpu=cpu,
    )
    for i, tint in enumerate([(170, 20, 20), (20, 170, 20), (20, 20, 170)]):
        vec = np.zeros(_DIM, dtype="float32")
        vec[:3] = tint
        vec /= np.linalg.norm(vec)
        store.write_photo_embedding(
            f"d{i}",
            f"p{i}",
            embedding=vec.tolist(),
            embedding_model_id=FakeEmbedder.model_id,
            quality=None,  # type: ignore[arg-type]
        )
    pipeline.rebuild_index()
    return pipeline


def _tinted() -> bytes:
    rng = np.random.default_rng(7)
    pixels = rng.integers(0, 60, (240, 240, 3), dtype=np.uint8)
    pixels[..., 0] += 150
    return _jpeg(Image.fromarray(pixels))


@pytest.mark.parametrize(
    ("breed", "client"),
    [
        (MassBreed(0.95), _client()),  # phone box accepted: speculative embed is kept
        (MassBreed(0.2), _client()),  # phone box turned down: speculative embed thrown away
        (MassBreed(0.95), None),  # no phone box: breed beside embed on the server crop
    ],
)
def test_parallel_gives_the_same_answer_as_sequential(
    breed: MassBreed, client: ClientDetection | None
) -> None:
    sequential = _pipeline(ScanCpu(Settings(), viewers=lambda: 0), breed)
    parallel = _pipeline(ScanCpu(BERRY, viewers=lambda: 0, set_threads=lambda n: None), breed)
    a = sequential.analyze(_tinted(), None, client)
    b = parallel.analyze(_tinted(), None, client)
    dump = lambda r: json.dumps(r.model_dump(mode="json"), sort_keys=True)  # noqa: E731
    assert dump(a) == dump(b)
    assert a.match.candidates  # a real search happened, not two empty answers
