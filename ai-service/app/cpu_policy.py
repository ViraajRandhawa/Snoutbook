"""How much CPU a scan may take on berry (ADR-0034).

Scans come first on berry, Minecraft included, except while someone is
streaming on Jellyfin. So the policy has two settings:

- **nobody streaming:** ``scan_threads`` torch threads per stage, and breed and
  embed run at the same time when ``scan_parallel`` is on;
- **someone streaming:** ``scan_threads_streaming`` threads, one stage at a time
  (the modest pre-ADR-0034 settings).

Streaming comes from the idle gate's ``status.json`` field ``viewers`` (idle
browsers are already left out), read at most every ``viewers_cache_seconds``. A
missing or unreadable file means nobody is streaming.

``scan_threads = 0`` (the default) leaves torch alone: Modal and Cloud Run keep
their own thread counts and never read the file.

torch's thread count is per OS thread under OpenMP, so ``threads_here()`` is
called in each thread that runs a model, not once at startup.
"""

from __future__ import annotations

import json
import logging
from collections.abc import Callable
from dataclasses import dataclass
from time import monotonic

from app.config import Settings

logger = logging.getLogger(__name__)


def _read_viewers(path: str) -> int:
    try:
        with open(path) as f:
            return int(json.load(f).get("viewers") or 0)
    except (OSError, ValueError, TypeError, AttributeError):
        return 0


@dataclass(frozen=True)
class ScanPlan:
    threads: int  # 0 = leave torch's own count
    parallel: bool
    streaming: bool


class ScanCpu:
    def __init__(
        self,
        settings: Settings,
        *,
        viewers: Callable[[], int] | None = None,
        clock: Callable[[], float] = monotonic,
        set_threads: Callable[[int], None] | None = None,
    ) -> None:
        self._s = settings
        self._viewers = viewers or (lambda: _read_viewers(settings.idle_gate_status_path))
        self._clock = clock
        self._set_threads = set_threads
        self._read_at = float("-inf")
        self._streaming = False

    def streaming(self) -> bool:
        now = self._clock()
        if now - self._read_at >= self._s.viewers_cache_seconds:
            self._streaming = self._viewers() > 0
            self._read_at = now
        return self._streaming

    def plan(self) -> ScanPlan:
        """The settings for the scan about to run."""
        if self._s.scan_threads <= 0:
            return ScanPlan(threads=0, parallel=False, streaming=False)
        if self.streaming():
            return ScanPlan(self._s.scan_threads_streaming, parallel=False, streaming=True)
        return ScanPlan(self._s.scan_threads, parallel=self._s.scan_parallel, streaming=False)

    def threads_here(self, n: int) -> None:
        """Set torch's intra-op threads for the calling thread (0 = leave it)."""
        if n <= 0:
            return
        if self._set_threads is None:
            import torch  # deferred: stub mode never imports torch

            self._set_threads = torch.set_num_threads
        self._set_threads(n)
