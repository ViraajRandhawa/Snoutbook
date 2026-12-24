"""Sharing a small machine (ADR-0032): one scan at a time, off the event loop,
and a polite 503 when the host's own work comes first.

Every CPU-heavy route (scan, breed, index) runs its pipeline call through
``LoadGuard.run``: in a worker thread, so healthz and the queue counter stay live
while a scan computes, and behind a semaphore of ``shed_max_inflight`` (1), so
torch never runs two models at once on four cores.

With ``shed_enabled`` (berry only) a request is refused with 503 SERVER_BUSY +
``Retry-After`` instead of waiting when:

- a scan is running and ``shed_max_queued`` more are already waiting;
- someone is streaming on Jellyfin and the 1-minute load is over
  ``shed_load_with_viewers`` (ADR-0034: scans come before Minecraft, not
  before a stream);
- this container's own CPU pressure (its cgroup's ``cpu.pressure``, ``some
  avg10``: the share of the last 10 s in which a thread of ours was ready to run
  and waited for a CPU) is over ``shed_cpu_psi``. That is "scans are slow right
  now", which the load average isn't: berry's heavy work runs niced and
  ionice-idle (heavy-run), so it lifts the load to 9-11 while our cgroup's
  higher weight still gets the CPU first (measured 2026-12-15: load 5-7, 72 %
  idle, our wait 1.8 % on one thread and 5.9 % on two; 50 % on four when the
  cores really were taken). An idle service reads 0 here, so the first scan after
  a quiet spell always runs, and its own wait decides the next ones;
- the 1-minute load is over ``shed_load`` regardless: a backstop for a host
  that is truly swamped (four runnable tasks a core), no longer the signal;
- this container's own memory pressure (its cgroup's ``memory.pressure``, ``some
  avg10``) is over ``shed_mem_psi``: our threads are waiting for memory. The
  host's own reading also counts every other container's swapping, so it shed
  while ours waited 0 % (ADR-0055);
- the host's memory pressure is over ``shed_host_mem_psi``: the backstop.

The app treats that 503 like any other Pi failure and goes to Modal once.
Viewers come from the idle gate's ``status.json`` (``app.cpu_policy``); a
missing or unreadable file means nobody is streaming. Its age means nothing:
the gate rewrites it only when something changes, so a quiet hour leaves it
an hour old (measured on berry 2026-11-21). A dead gate is berry doctor's job.

With ``busy_marker_path`` set (berry only) every heavy request touches that file,
at most once per ``BUSY_MARK_EVERY`` seconds so the SD card sees two writes a
minute at most. The host's subfix local ASR waits while it is under two minutes
old (sb33: subfix made the photo filter about 2.5x slower).
"""

from __future__ import annotations

import asyncio
import logging
import os
import time
from collections.abc import Callable
from typing import TypeVar

from starlette.concurrency import run_in_threadpool

from app.config import Settings
from app.cpu_policy import _read_viewers
from app.errors import PipelineError, RateLimited

logger = logging.getLogger(__name__)

T = TypeVar("T")

BUSY_MARK_EVERY = 30.0


class ServerBusy(PipelineError):
    code, status = "SERVER_BUSY", 503
    log_level = logging.INFO  # deliberate shedding, not an incident

    def __init__(self, reason: str, retry_after: int) -> None:
        super().__init__("The server is busy. Please try again.", detail={"reason": reason})
        self.reason = reason
        self.headers = {"Retry-After": str(retry_after)}


def _read_load() -> float:
    return os.getloadavg()[0]


def _read_cpu_psi(path: str = "/sys/fs/cgroup/cpu.pressure") -> float:
    """This cgroup's CPU ``some avg10`` (the container's own, under cgroup v2);
    0.0 where it isn't exposed, which turns the rule off (the load backstop stays)."""
    return _read_mem_psi(path)


def _read_own_mem_psi(path: str = "/sys/fs/cgroup/memory.pressure") -> float:
    """This cgroup's memory ``some avg10``; 0.0 (rule off) where it isn't exposed."""
    return _read_mem_psi(path)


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


# One account's heavy calls beyond the one running. The guard's default is
# none. The app sends a new dog's index calls all at once and unawaited, one per
# photo (kMaxDogPhotos = 5, supabase_dog_repository.dart), so those wait their
# turn. The app's own calls also wait behind them: the Edit sheet uploads the
# next photo while the last one's index call still runs (addBodyPhotos fires it
# unawaited), and a scan or an Add can follow a new dog straight away. A 429
# there would refuse the person's own next step, so those routes pass
# OWN_CALLS_WAITING. Waiting calls hold no place in the guard, only a turn.
PER_UID_WAITING = 0
INDEX_PER_UID_WAITING = 5
OWN_CALLS_WAITING = INDEX_PER_UID_WAITING


class _Turn:
    def __init__(self) -> None:
        self.lock = asyncio.Lock()
        self.users = 0


class LoadGuard:
    def __init__(
        self,
        settings: Settings,
        *,
        load: Callable[[], float] = _read_load,
        mem_psi: Callable[[], float] = _read_own_mem_psi,
        host_mem_psi: Callable[[], float] = _read_mem_psi,
        viewers: Callable[[], int] | None = None,
        cpu_psi: Callable[[], float] = _read_cpu_psi,
    ) -> None:
        self._settings = settings
        self._sem = asyncio.Semaphore(max(1, settings.shed_max_inflight))
        self._load = load
        self._mem_psi = mem_psi
        self._host_mem_psi = host_mem_psi
        self._cpu_psi = cpu_psi
        self._viewers = viewers or (lambda: _read_viewers(settings.idle_gate_status_path))
        self.inflight = 0
        self.queued = 0
        self.shed: dict[str, int] = {}
        self._marked = -BUSY_MARK_EVERY
        self._turns: dict[str, _Turn] = {}  # event-loop only: no lock needed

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
        if load > s.shed_load_with_viewers and self._viewers() > 0:
            return "load_with_viewers"
        if self._cpu_psi() > s.shed_cpu_psi:
            return "cpu"
        if self._mem_psi() > s.shed_mem_psi:
            return "memory"
        if self._host_mem_psi() > s.shed_host_mem_psi:
            return "memory_host"
        return None

    def _mark_busy(self) -> None:
        path = self._settings.busy_marker_path
        now = time.monotonic()
        if not path or now - self._marked < BUSY_MARK_EVERY:
            return
        self._marked = now
        try:
            with open(path, "a"):
                os.utime(path)
        except OSError as exc:
            logger.warning("busy marker not written", extra={"error": str(exc)})

    async def run(
        self,
        fn: Callable[..., T],
        *args: object,
        uid: str | None = None,
        may_wait: int = PER_UID_WAITING,
    ) -> T:
        """``fn(*args)`` in the thread pool, or ServerBusy.

        With ``uid``, one account has one heavy call in the guard at a time, so
        it holds at most one place and everyone else still gets the other
        (security review H7). A second call while one runs is a 429, not a
        503 (the app must not send that on to Modal), unless fewer than
        ``may_wait`` of that account's calls are already waiting: those take
        their turn one after another.
        """
        if uid is None:
            return await self._run(fn, *args)
        turn = self._turns.get(uid)
        if turn is None:
            turn = self._turns[uid] = _Turn()
        if turn.users > may_wait:
            raise RateLimited("You're scanning very fast — give it a moment.")
        turn.users += 1
        try:
            async with turn.lock:
                return await self._run(fn, *args)
        finally:
            turn.users -= 1
            if turn.users == 0:
                del self._turns[uid]

    async def _run(self, fn: Callable[..., T], *args: object) -> T:
        self._mark_busy()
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
