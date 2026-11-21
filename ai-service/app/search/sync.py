"""Keeping a process's in-memory gallery in step with Firestore (ADR-0032).

The listener (``FirebaseAdminStore.watch_index``) turns Firestore snapshots into
the plain change records below, so the pipeline never sees a Firestore type and
tests can drive it with no SDK at all.

``SyncStats`` counts what the copy cost in reads. A listener's first snapshot
reads every matching document and so does every reconnect the client makes, so
the counters are how a person checks daily usage against the free tier's 50k
reads. They are approximate: a resume the client handles internally shows up
only as the documents it re-delivers.
"""

from __future__ import annotations

import threading
from dataclasses import dataclass, field
from datetime import UTC, datetime
from typing import Protocol

from app.pipeline.ranking import DogMeta


@dataclass(frozen=True)
class PhotoChange:
    """A photo document added, changed or removed. ``vector`` None = gone
    (deleted, or no longer embedded with the active model)."""

    photo_id: str
    dog_id: str
    vector: list[float] | None


@dataclass(frozen=True)
class DogChange:
    """A dog document added, changed or removed. ``meta`` None = deleted."""

    dog_id: str
    meta: DogMeta | None


class WatchHandle(Protocol):
    def alive(self) -> bool: ...

    def close(self) -> None: ...


def _now() -> str:
    return datetime.now(UTC).isoformat(timespec="seconds")


@dataclass
class SyncStats:
    listen_starts: int = 0
    full_reads: int = 0
    docs_read: int = 0
    changes_applied: int = 0
    since: str = field(default_factory=_now)
    synced_at: str | None = None
    _lock: threading.Lock = field(default_factory=threading.Lock, repr=False)

    def record_full_read(self, docs: int) -> None:
        with self._lock:
            self.full_reads += 1
            self.docs_read += docs
            self.synced_at = _now()

    def record_snapshot(self, docs: int) -> None:
        """Documents a listener callback delivered (each one a billed read)."""
        with self._lock:
            self.docs_read += docs

    def record_initial_snapshot(self) -> None:
        with self._lock:
            self.full_reads += 1

    def record_changes(self, n: int) -> None:
        with self._lock:
            self.changes_applied += n
            self.synced_at = _now()

    def as_dict(self) -> dict[str, int | str | None]:
        with self._lock:
            return {
                "listenStarts": self.listen_starts,
                "fullReads": self.full_reads,
                "docsRead": self.docs_read,
                "changesApplied": self.changes_applied,
                "since": self.since,
            }
