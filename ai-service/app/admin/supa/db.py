"""A few Postgres connections for the service, used from many threads.

The service talks to the project's Postgres as the ``postgres`` role through the
session pooler (IPv4; the free plan's direct host is IPv6 only). That role is
"the service" to the schema (``public.is_service()``): no JWT claims are set, so
the guards that hold for app users do not apply, as with the Admin SDK.

Up to ``size`` connections (security review H17: with one connection behind
one lock, one slow query held up every scan, index call and board write). Each
statement may run ``statement_timeout`` (30 s), so a stuck one ends instead of
holding a connection forever. Every call is its own transaction. A broken
connection is replaced and the call tried once more; a query Postgres
cancelled is not retried, since it would only time out again.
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

STATEMENT_TIMEOUT = "30s"


def read_secret(path: str, what: str) -> str:
    if not path:
        raise RuntimeError(f"{what}: no file configured")
    value = Path(path).read_text(encoding="utf-8").strip()
    if not value:
        raise RuntimeError(f"{what}: {path} is empty")
    return value


class Db:
    def __init__(
        self, dsn: str, *, connect: Callable[[str], Any] | None = None, size: int = 3
    ) -> None:
        self._dsn = dsn
        self._connect = connect or _psycopg_connect
        self._idle: list[Any] = []
        self._lock = threading.Lock()  # guards _idle only
        self._slots = threading.BoundedSemaphore(size)

    @classmethod
    def from_file(cls, path: str) -> Db:
        return cls(read_secret(path, "SUPABASE_DB_URL_FILE"))

    def _take(self) -> Any:  # noqa: ANN401
        with self._lock:
            while self._idle:
                conn = self._idle.pop()
                if not conn.closed:
                    return conn
        return self._connect(self._dsn)

    def _give_back(self, conn: Any) -> None:  # noqa: ANN401
        if conn.closed or getattr(conn, "broken", False):
            return
        with self._lock:
            self._idle.append(conn)

    def run(self, work: Callable[[Any], T]) -> T:
        """``work(cursor)`` in one transaction; one retry on a dropped connection.

        The retry always connects afresh (sb15's audit of #130): after a quiet
        night the pooler has dropped every idle connection, and psycopg reports
        ``closed=False`` until one is used, so a second idle one would fail too.
        The idle list is emptied for the same reason.
        """
        import psycopg

        with self._slots:
            for attempt in (1, 2):
                conn = self._take() if attempt == 1 else self._connect(self._dsn)
                try:
                    with conn.transaction(), conn.cursor() as cur:
                        result = work(cur)
                except psycopg.errors.QueryCanceled:
                    self._give_back(conn)  # the connection is fine; the query was not
                    raise
                except psycopg.OperationalError:
                    with contextlib.suppress(Exception):  # already broken
                        conn.close()
                    self._drop_idle()  # dropped together, most likely
                    if attempt == 2:
                        raise
                    logger.warning("postgres connection dropped; reconnecting")
                    continue
                except BaseException:
                    self._give_back(conn)
                    raise
                self._give_back(conn)
                return result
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

    def all(
        self,
        sql: str,
        params: tuple[Any, ...] | dict[str, Any] = (),
        *,
        binary: bool = False,
    ) -> list[tuple[Any, ...]]:
        """Every row. ``binary``: values travel as bytes, not text (embeddings)."""

        def work(cur: Any) -> list[tuple[Any, ...]]:  # noqa: ANN401
            cur.execute(sql, params, binary=binary)
            return list(cur.fetchall())

        return self.run(work)

    def _drop_idle(self) -> None:
        with self._lock:
            idle, self._idle = self._idle, []
        for conn in idle:
            with contextlib.suppress(Exception):
                conn.close()

    def close(self) -> None:
        with self._lock:
            idle, self._idle = self._idle, []
        for conn in idle:
            with contextlib.suppress(Exception):
                conn.close()


def _psycopg_connect(dsn: str) -> Any:  # noqa: ANN401 — psycopg.Connection
    import psycopg

    # prepare_threshold=None: the pooler may hand statements to other backends.
    conn = psycopg.connect(
        dsn,
        autocommit=True,
        prepare_threshold=None,
        connect_timeout=10,
        application_name="snoutbook-ai",
    )
    # SET rather than a startup ``options``: the pooler does not pass those on.
    try:
        conn.execute(f"set statement_timeout = '{STATEMENT_TIMEOUT}'")
    except BaseException:
        conn.close()  # don't leak it to the pooler's connection limit
        raise
    return conn
