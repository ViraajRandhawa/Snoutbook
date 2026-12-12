"""Db: a few connections, no retry of a cancelled query, broken ones replaced (H17)."""

from __future__ import annotations

import contextlib
import threading
from typing import Any

import psycopg
import pytest

from app.admin.supa.db import Db


class FakeConn:
    def __init__(self, n: int) -> None:
        self.n = n
        self.closed = False
        self.broken = False

    def transaction(self) -> contextlib.AbstractContextManager[None]:
        return contextlib.nullcontext()

    def cursor(self) -> contextlib.AbstractContextManager[FakeConn]:
        return contextlib.nullcontext(self)

    def close(self) -> None:
        self.closed = True


def pool(size: int = 3) -> tuple[Db, list[FakeConn]]:
    made: list[FakeConn] = []

    def connect(dsn: str) -> FakeConn:
        made.append(FakeConn(len(made)))
        return made[-1]

    return Db("dsn", connect=connect, size=size), made


def test_a_slow_query_does_not_hold_up_another() -> None:
    db, made = pool()
    inside, release = threading.Event(), threading.Event()

    def slow(cur: FakeConn) -> int:
        inside.set()
        release.wait(5)
        return cur.n

    t = threading.Thread(target=db.run, args=(slow,))
    t.start()
    assert inside.wait(5)
    assert db.run(lambda cur: cur.n) == 1  # a second connection, not a wait
    release.set()
    t.join()
    assert db.run(lambda cur: cur.n) in (0, 1)  # reused, not a third
    assert len(made) == 2


def test_no_more_than_size_connections_at_once() -> None:
    db, made = pool(size=2)
    gate = threading.Barrier(2, timeout=5)
    held = threading.Event()

    def hold(cur: FakeConn) -> None:
        gate.wait()
        held.wait(5)

    threads = [threading.Thread(target=db.run, args=(hold,)) for _ in range(2)]
    for t in threads:
        t.start()
    third = threading.Thread(target=db.run, args=(lambda cur: None,))
    third.start()
    third.join(0.2)
    assert third.is_alive() and len(made) == 2  # waits for a slot
    held.set()
    for t in [*threads, third]:
        t.join(5)
    assert len(made) == 2


def test_a_cancelled_query_is_not_run_again() -> None:
    db, made = pool()
    calls: list[int] = []

    def cancelled(cur: FakeConn) -> None:
        calls.append(cur.n)
        raise psycopg.errors.QueryCanceled("canceling statement due to statement timeout")

    with pytest.raises(psycopg.errors.QueryCanceled):
        db.run(cancelled)
    assert calls == [0]
    assert db.run(lambda cur: cur.n) == 0  # its connection was still good


def test_a_dropped_connection_is_replaced_once() -> None:
    db, made = pool()
    calls: list[int] = []

    def drops_first(cur: FakeConn) -> int:
        calls.append(cur.n)
        if cur.n == 0:
            raise psycopg.OperationalError("server closed the connection")
        return cur.n

    assert db.run(drops_first) == 1
    assert calls == [0, 1] and made[0].closed

    def always_drops(cur: Any) -> None:
        raise psycopg.OperationalError("down")

    with pytest.raises(psycopg.OperationalError):
        db.run(always_drops)


def test_an_error_in_the_work_keeps_the_connection() -> None:
    db, made = pool()
    with pytest.raises(ValueError):
        db.run(lambda cur: (_ for _ in ()).throw(ValueError("bad row")))
    assert db.run(lambda cur: cur.n) == 0 and len(made) == 1
