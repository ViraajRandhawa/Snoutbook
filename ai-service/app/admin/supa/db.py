"""One Postgres connection for the service, used from many threads.

The service talks to the project's Postgres as the ``postgres`` role through the
session pooler (IPv4; the free plan's direct host is IPv6 only). That role is
"the service" to the schema (``public.is_service()``): no JWT claims are set, so
the guards that hold for app users do not apply, as with the Admin SDK.

Low traffic (a beta's scans), so one connection behind a lock is enough; a
broken one is replaced on the next call. Every call is its own transaction.
"""

from __future__ import annotations

import contextlib
import logging
import threading
from collections.abc import Callable
from pathlib import Path
from typing import Any, TypeVar

logger = logging.getLogger(__name__)
T = TypeVar("T")


def read_secret(path: str, what: str) -> str:
    if not path:
        raise RuntimeError(f"{what}: no file configured")
    value = Path(path).read_text(encoding="utf-8").strip()
    if not value:
        raise RuntimeError(f"{what}: {path} is empty")
    return value


class Db:
    def __init__(self, dsn: str, *, connect: Callable[[str], Any] | None = None) -> None:
        self._dsn = dsn
        self._connect = connect or _psycopg_connect
        self._conn: Any = None
        self._lock = threading.Lock()

    @classmethod
    def from_file(cls, path: str) -> Db:
        return cls(read_secret(path, "SUPABASE_DB_URL_FILE"))

    def run(self, work: Callable[[Any], T]) -> T:
        """``work(cursor)`` in one transaction; one retry on a dropped connection."""
        import psycopg

        with self._lock:
            for attempt in (1, 2):
                conn = self._conn
                if conn is None or conn.closed:
                    conn = self._conn = self._connect(self._dsn)
                try:
                    with conn.transaction(), conn.cursor() as cur:
                        return work(cur)
                except psycopg.OperationalError:
                    self._conn = None
                    with contextlib.suppress(Exception):  # already broken
                        conn.close()
                    if attempt == 2:
                        raise
                    logger.warning("postgres connection dropped; reconnecting")
        raise AssertionError("unreachable")

    def one(self, sql: str, params: tuple[Any, ...] | dict[str, Any] = ()) -> Any:  # noqa: ANN401
        """The first column of the first row; None without one (or without rows)."""

        def work(cur: Any) -> Any:  # noqa: ANN401
            cur.execute(sql, params)
            if cur.description is None:  # a statement without rows
                return None
            row = cur.fetchone()
            return row[0] if row else None

        return self.run(work)

    def all(self, sql: str, params: tuple[Any, ...] | dict[str, Any] = ()) -> list[tuple[Any, ...]]:
        def work(cur: Any) -> list[tuple[Any, ...]]:  # noqa: ANN401
            cur.execute(sql, params)
            return list(cur.fetchall())

        return self.run(work)

    def close(self) -> None:
        with self._lock:
            if self._conn is not None:
                self._conn.close()
                self._conn = None


def _psycopg_connect(dsn: str) -> Any:  # noqa: ANN401 — psycopg.Connection
    import psycopg

    # prepare_threshold=None: the pooler may hand statements to other backends.
    return psycopg.connect(
        dsn,
        autocommit=True,
        prepare_threshold=None,
        connect_timeout=10,
        application_name="snoutbook-ai",
    )
