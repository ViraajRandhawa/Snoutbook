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
from app.load_guard import LoadGuard, ServerBusy, _read_mem_psi, _read_players
from app.main import create_app


def _guard(load: float = 0.5, psi: float = 0.0, players: int | None = 0, **kw: Any) -> LoadGuard:
    settings = Settings(shed_enabled=True, **kw)
    return LoadGuard(settings, load=lambda: load, mem_psi=lambda: psi, players=lambda: players)


@pytest.mark.parametrize(
    ("load", "psi", "players", "reason"),
    [
        (0.5, 0.0, 0, None),
        (3.7, 0.0, 2, None),  # the measured burst: MC kept 20 TPS (ADR-0032)
        (5.0, 0.0, 0, None),  # busy but nobody on MC
        (5.0, 0.0, 2, "load_with_players"),
        (5.0, 0.0, None, "load_with_players"),  # unknown counts as present
        (6.1, 0.0, 0, "load"),
        (0.5, 12.0, 0, "memory"),
    ],
)
def test_busy_reasons(load: float, psi: float, players: int | None, reason: str | None) -> None:
    assert _guard(load, psi, players).busy_reason() == reason


def test_disabled_never_sheds() -> None:
    g = LoadGuard(
        Settings(shed_enabled=False), load=lambda: 99.0, mem_psi=lambda: 99.0, players=lambda: 9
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


def test_players_file(tmp_path: Path) -> None:
    f = tmp_path / "status.json"
    assert _read_players(str(f)) is None  # missing: unknown, counts as present
    f.write_text(json.dumps({"players": 3}))
    assert _read_players(str(f)) == 3
    old = time.time() - 7200
    os.utime(f, (old, old))
    assert _read_players(str(f)) == 3  # the gate writes on change only; age is not staleness
    f.write_text("{not json")
    assert _read_players(str(f)) is None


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
    app.state.load_guard = _guard(load=9.0)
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
    app.state.load_guard = _guard(load=5.0, players=1)
    r = TestClient(app).get("/v1/healthz")
    assert r.status_code == 503
    assert r.json()["error"]["detail"] == {"reason": "load_with_players"}


def test_shedding_logs_at_info_not_error(caplog: pytest.LogCaptureFixture) -> None:
    """A shedding Pi answers the healthcheck every minute; that is not an incident."""
    app = create_app()
    app.state.load_guard = _guard(load=9.0, players=0)
    log = logging.getLogger("pawid")  # does not propagate to the root caplog sees
    log.addHandler(caplog.handler)
    try:
        with caplog.at_level("INFO", logger="pawid"):
            assert TestClient(app).get("/v1/healthz").status_code == 503
    finally:
        log.removeHandler(caplog.handler)
    busy = [r for r in caplog.records if "SERVER_BUSY" in r.getMessage()]
    assert busy and all(r.levelname == "INFO" for r in busy)
