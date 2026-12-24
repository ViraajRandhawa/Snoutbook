"""ADR-0032: one heavy request at a time, and 503 SERVER_BUSY when berry's own
work comes first. Every signal is injected; nothing reads the real host."""

from __future__ import annotations

import asyncio
import json
import logging
import os
import time
from pathlib import Path
from typing import Any

import pytest
from fastapi.testclient import TestClient

from app.config import Settings
from app.cpu_policy import _read_viewers
from app.load_guard import LoadGuard, ServerBusy, _read_cpu_psi, _read_mem_psi, _read_own_mem_psi
from app.main import create_app


def _guard(
    load: float = 0.5,
    psi: float = 0.0,
    viewers: int = 0,
    cpu: float = 0.0,
    host_psi: float = 0.0,
    **kw: Any,
) -> LoadGuard:
    settings = Settings(shed_enabled=True, **kw)
    return LoadGuard(
        settings,
        load=lambda: load,
        mem_psi=lambda: psi,
        host_mem_psi=lambda: host_psi,
        viewers=lambda: viewers,
        cpu_psi=lambda: cpu,
    )


@pytest.mark.parametrize(
    ("load", "psi", "viewers", "reason"),
    [
        (0.5, 0.0, 0, None),
        (3.7, 0.0, 2, None),
        (5.0, 0.0, 0, None),  # busy but nobody streaming: scans come first (ADR-0034)
        (5.0, 0.0, 2, "load_with_viewers"),
        (10.5, 0.0, 0, None),  # niced heavy-run work lifts the load; it isn't our wait
        (16.1, 0.0, 0, "load"),  # the backstop
        (0.5, 12.0, 0, "memory"),
    ],
)
def test_busy_reasons(load: float, psi: float, viewers: int, reason: str | None) -> None:
    assert _guard(load, psi, viewers).busy_reason() == reason


def test_disabled_never_sheds() -> None:
    g = LoadGuard(
        Settings(shed_enabled=False), load=lambda: 99.0, mem_psi=lambda: 99.0, viewers=lambda: 9
    )
    assert g.busy_reason() is None


def test_queue_full_sheds_the_third() -> None:
    g = _guard()

    async def main() -> list[Any]:
        gate = asyncio.Event()

        def slow() -> str:
            while not gate.is_set():
                time.sleep(0.01)
            return "done"

        a = asyncio.create_task(g.run(slow))
        await asyncio.sleep(0.05)
        b = asyncio.create_task(g.run(lambda: "second"))
        await asyncio.sleep(0.05)
        assert (g.inflight, g.queued) == (1, 1)
        with pytest.raises(ServerBusy) as busy:
            await g.run(lambda: "third")
        assert busy.value.headers == {"Retry-After": "60"}
        gate.set()
        return [await a, await b]

    assert asyncio.run(main()) == ["done", "second"]
    assert g.shed == {"queue_full": 1}
    assert (g.inflight, g.queued) == (0, 0)


def test_viewers_file(tmp_path: Path) -> None:
    f = tmp_path / "status.json"
    assert _read_viewers(str(f)) == 0  # missing: nobody streaming (ADR-0034)
    f.write_text(json.dumps({"viewers": 3, "players": 5}))
    assert _read_viewers(str(f)) == 3
    old = time.time() - 7200
    os.utime(f, (old, old))
    assert _read_viewers(str(f)) == 3  # the gate writes on change only; age is not staleness
    f.write_text("{not json")
    assert _read_viewers(str(f)) == 0


@pytest.mark.parametrize(("cpu", "reason"), [(5.9, None), (39.9, None), (50.0, "cpu")])
def test_our_own_cpu_wait_sheds_not_the_hosts_load(cpu: float, reason: str | None) -> None:
    # Measured on berry 2026-12-15 at load 5-7: 1.8-5.9 % with the CPU ours, 50 %
    # when four threads found the cores taken.
    assert _guard(load=9.0, cpu=cpu).busy_reason() == reason


def test_cpu_psi_reads_the_cgroup_file(tmp_path: Path) -> None:
    f = tmp_path / "cpu.pressure"
    f.write_text(
        "some avg10=41.20 avg60=3.00 avg300=1.00 total=1\nfull avg10=0 avg60=0 avg300=0 total=1\n"
    )
    assert _read_cpu_psi(str(f)) == 41.2
    assert _read_cpu_psi(str(tmp_path / "missing")) == 0.0  # no cgroup v2: rule off


@pytest.mark.parametrize(
    ("own", "host", "reason"),
    [
        (0.0, 15.0, None),  # another container swapping in, ours never waited (ADR-0055)
        (0.0, 41.0, "memory_host"),  # the backstop
        (12.0, 15.0, "memory"),
    ],
)
def test_memory_sheds_on_our_own_wait(own: float, host: float, reason: str | None) -> None:
    assert _guard(psi=own, host_psi=host).busy_reason() == reason


def test_own_mem_psi_reads_the_cgroup_file(tmp_path: Path) -> None:
    f = tmp_path / "memory.pressure"
    f.write_text("some avg10=12.50 avg60=3.00 avg300=1.00 total=1\n")
    assert _read_own_mem_psi(str(f)) == 12.5
    assert _read_own_mem_psi(str(tmp_path / "missing")) == 0.0  # no cgroup v2: rule off


def test_mem_psi(tmp_path: Path) -> None:
    f = tmp_path / "memory"
    f.write_text(
        "some avg10=12.50 avg60=3.00 avg300=1.00 total=1\n"
        "full avg10=1.00 avg60=0 avg300=0 total=1\n"
    )
    assert _read_mem_psi(str(f)) == 12.5
    assert _read_mem_psi(str(tmp_path / "missing")) == 0.0


def test_busy_route_answers_503_with_retry_after(jpeg_bytes: bytes) -> None:
    app = create_app()
    app.state.load_guard = _guard(cpu=60.0)
    client = TestClient(app)
    r = client.post("/v1/analyze", files={"image": ("d.jpg", jpeg_bytes, "image/jpeg")})
    assert r.status_code == 503
    assert r.headers["Retry-After"] == "60"
    assert r.json()["error"]["code"] == "SERVER_BUSY"


def test_drain_answers_503_everywhere() -> None:
    client = TestClient(create_app(Settings(ai_drain=True)))
    r = client.get("/v1/healthz")
    assert r.status_code == 503
    assert r.json()["error"]["code"] == "DRAINING"


def test_healthz_reports_queue(client: TestClient) -> None:
    body = client.get("/v1/healthz").json()
    assert body["load"] == {"inflight": 0, "queued": 0, "shed": {}}
    assert "indexMode" not in body  # stub pipeline keeps no Firestore copy


def test_busy_healthz_tells_the_app_early() -> None:
    app = create_app()
    app.state.load_guard = _guard(load=5.0, viewers=1)
    r = TestClient(app).get("/v1/healthz")
    assert r.status_code == 503
    assert r.json()["error"]["detail"] == {"reason": "load_with_viewers"}


def test_shedding_logs_at_info_not_error(caplog: pytest.LogCaptureFixture) -> None:
    """A shedding Pi answers the healthcheck every minute; that is not an incident."""
    app = create_app()
    app.state.load_guard = _guard(cpu=60.0, viewers=0)
    log = logging.getLogger("pawid")  # does not propagate to the root caplog sees
    log.addHandler(caplog.handler)
    try:
        with caplog.at_level("INFO", logger="pawid"):
            assert TestClient(app).get("/v1/healthz").status_code == 503
    finally:
        log.removeHandler(caplog.handler)
    busy = [r for r in caplog.records if "SERVER_BUSY" in r.getMessage()]
    assert busy and all(r.levelname == "INFO" for r in busy)
    # The reason is logged too, so a week of logs shows which rule shed (#185).
    assert all(getattr(r, "reason", None) == "cpu" for r in busy)


def test_heavy_requests_touch_the_busy_marker_at_most_every_30s(tmp_path: Path) -> None:
    marker = tmp_path / "busy"
    g = _guard(busy_marker_path=str(marker))
    assert asyncio.run(g.run(lambda: "a")) == "a"
    assert time.time() - marker.stat().st_mtime < 5  # created: subfix pauses
    os.utime(marker, (0, 0))
    asyncio.run(g.run(lambda: "b"))
    assert marker.stat().st_mtime == 0  # within 30 s: no second write to the SD card
    g._marked -= 31
    asyncio.run(g.run(lambda: "c"))
    assert time.time() - marker.stat().st_mtime < 5


def test_an_unwritable_busy_marker_never_fails_a_request(tmp_path: Path) -> None:
    g = _guard(busy_marker_path=str(tmp_path / "missing-dir" / "busy"))
    assert asyncio.run(g.run(lambda: "ok")) == "ok"
    assert not (tmp_path / "missing-dir").exists()
