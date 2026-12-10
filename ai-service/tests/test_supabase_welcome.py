"""The welcome queue's SQL against the real schema (skipped without SB_TEST_DSN)."""

from __future__ import annotations

import os
import uuid
from collections.abc import Iterator

import pytest

from app.admin.supa import welcome
from app.admin.supa.db import Db

DSN = os.environ.get("SB_TEST_DSN", "")
pytestmark = pytest.mark.skipif(not DSN, reason="SB_TEST_DSN not set")


@pytest.fixture
def db() -> Iterator[Db]:
    d = Db(DSN)
    d.one("delete from welcome_emails")
    yield d
    d.close()


def user(db: Db) -> str:
    uid = str(uuid.uuid4())
    db.one(
        "insert into auth.users (id, email, email_confirmed_at) values (%s, %s, now())",
        (uid, f"{uid}@example.com"),
    )
    return uid


def row(db: Db, uid: str) -> tuple[int, bool]:
    return db.all(
        "select attempts, sent_at is not null from welcome_emails where user_id = %s", (uid,)
    )[0]


def test_queued_once_sent_once(db: Db) -> None:
    uid, out = user(db), []
    limits = {"per_hour": 30, "per_day": 80, "sleep": lambda _: None}
    assert welcome.drain(db, lambda to, key: out.append(key), **limits) == 1
    assert welcome.drain(db, lambda to, key: out.append(key), **limits) == 0
    assert out == [f"welcome-{uid}"] and row(db, uid) == (1, True)


def test_a_failure_waits_before_the_next_try(db: Db) -> None:
    uid = user(db)

    def fail(*_: str) -> None:
        raise RuntimeError("down")

    limits = {"per_hour": 30, "per_day": 80}
    assert welcome.drain(db, fail, **limits) == 0
    assert welcome.claim(db) is None
    assert row(db, uid) == (1, False)


def test_backfill_queues_only_the_missing(db: Db) -> None:
    uid = user(db)
    db.one("delete from welcome_emails where user_id = %s", (uid,))
    before = welcome.backfill(db, queue=False)
    assert before >= 1
    assert welcome.backfill(db, queue=True) == before
    assert welcome.backfill(db, queue=True) == 0
    assert "waiting" in welcome.status(db)
