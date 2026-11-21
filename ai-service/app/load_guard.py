"""Sharing a small machine (ADR-0032): one scan at a time, off the event loop,
and a polite 503 when the host's own work comes first.

Every CPU-heavy route (scan, breed, index) runs its pipeline call through
``LoadGuard.run``: in a worker thread, so healthz and the queue counter stay live
while a scan computes, and behind a semaphore of ``shed_max_inflight`` (1), so
torch never runs two models at once on four cores.

With ``shed_enabled`` (berry only) a request is refused with 503 SERVER_BUSY +
``Retry-After`` instead of waiting when:

- a scan is running and ``shed_max_queued`` more are already waiting;
- someone is on the Minecraft server and the 1-minute load is over
  ``shed_load_with_players``;
- the 1-minute load is over ``shed_load`` regardless;
- memory pressure (PSI ``some avg10``) is over ``shed_mem_psi``.

The app treats that 503 like any other Pi failure and goes to Modal once.
Players come from the idle gate's ``status.json``; a file older than
``idle_gate_stale_seconds`` (or missing) counts as players present, the
cautious reading.
"""

from __future__ import annotations

import asyncio
import json
import logging
import os
import time
from collections.abc import Callable
from typing import TypeVar

from starlette.concurrency import run_in_threadpool

from app.config import Settings
from app.errors import PipelineError

logger = logging.getLogger(__name__)

T = TypeVar("T")


class ServerBusy(PipelineError):
    code, status = "SERVER_BUSY", 503
    log_level = logging.INFO  # deliberate shedding, not an incident

    def __init__(self, reason: str, retry_after: int) -> None:
        super().__init__("The server is busy. Please try again.", detail={"reason": reason})
        self.reason = reason
        self.headers = {"Retry-After": str(retry_after)}


def _read_load() -> float:
    return os.getloadavg()[0]


def _read_mem_psi(path: str = "/proc/pressure/memory") -> float:
    """``some avg10`` from PSI; 0.0 where the kernel doesn't expose it."""
    try:
        with open(path) as f:
            for line in f:
                if line.startswith("some "):
                    for part in line.split():
                        if part.startswith("avg10="):
                            return float(part[6:])
    except (OSError, ValueError):
        pass
    return 0.0


def _read_players(path: str, stale_seconds: int) -> int | None:
    """Players on the MC server per the idle gate, None when unknown."""
    try:
        if time.time() - os.stat(path).st_mtime > stale_seconds:
            return None
        with open(path) as f:
            players = json.load(f).get("players")
        return int(players) if players is not None else None
    except (OSError, ValueError, TypeError):
        return None


class LoadGuard:
    def __init__(
        self,
        settings: Settings,
        *,
        load: Callable[[], float] = _read_load,
        mem_psi: Callable[[], float] = _read_mem_psi,
        players: Callable[[], int | None] | None = None,
    ) -> None:
        self._settings = settings
        self._sem = asyncio.Semaphore(max(1, settings.shed_max_inflight))
        self._load = load
        self._mem_psi = mem_psi
        self._players = players or (
            lambda: _read_players(settings.idle_gate_status_path, settings.idle_gate_stale_seconds)
        )
        self.inflight = 0
        self.queued = 0
        self.shed: dict[str, int] = {}

    def busy_reason(self) -> str | None:
        """Why a new heavy request should be refused right now, or None."""
        s = self._settings
        if not s.shed_enabled:
            return None
        if self.inflight >= s.shed_max_inflight and self.queued >= s.shed_max_queued:
            return "queue_full"
        load = self._load()
        if load > s.shed_load:
            return "load"
        if load > s.shed_load_with_players:
            players = self._players()
            if players is None or players > 0:
                return "load_with_players"
        if self._mem_psi() > s.shed_mem_psi:
            return "memory"
        return None

    async def run(self, fn: Callable[..., T], *args: object) -> T:
        reason = self.busy_reason()
        if reason is not None:
            self.shed[reason] = self.shed.get(reason, 0) + 1
            logger.info(
                "SERVER_BUSY",
                extra={"reason": reason, "inflight": self.inflight, "queued": self.queued},
            )
            raise ServerBusy(reason, self._settings.shed_retry_after_seconds)
        self.queued += 1
        try:
            await self._sem.acquire()
        finally:
            self.queued -= 1
        self.inflight += 1
        try:
            return await run_in_threadpool(fn, *args)
        finally:
            self.inflight -= 1
            self._sem.release()

    def as_dict(self) -> dict[str, object]:
        return {"inflight": self.inflight, "queued": self.queued, "shed": dict(self.shed)}
