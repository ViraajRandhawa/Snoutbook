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


def test_auths_mail_of_today_holds_ours_back(db: Db) -> None:
    uid = user(db)
    before = welcome.sent(db)[1]
    db.one(
        "update auth.users set confirmation_sent_at = now(), email_change_sent_at = now(),"
        " recovery_sent_at = date_trunc('day', now(), 'UTC') - interval '1 minute' where id = %s",
        (uid,),
    )
    assert welcome.sent(db)[1] == before + 3  # the reset mail went yesterday
    limits = {"per_hour": 30, "sleep": lambda _: None}
    assert welcome.drain(db, lambda *_: None, per_day=before + 3, **limits) == 0
    assert row(db, uid) == (0, False)  # still queued, no attempt used
    assert welcome.drain(db, lambda *_: None, per_day=before + 4, **limits) == 1


def test_backfill_queues_only_the_missing(db: Db) -> None:
    uid = user(db)
    db.one("delete from welcome_emails where user_id = %s", (uid,))
    before = welcome.backfill(db, queue=False)
    assert before >= 1
    assert welcome.backfill(db, queue=True) == before
    assert welcome.backfill(db, queue=True) == 0
    assert "waiting" in welcome.status(db)


def test_the_invite_goes_to_exported_addresses_and_replaces_the_confirmation() -> None:
    d = Db(DSN)
    tag = uuid.uuid4().hex[:8]
    addr = [f"inv{i}-{tag}@example.com" for i in range(2)]
    try:
        for a in addr:
            d.one(
                "insert into android_waitlist (email, adult, email_consent)"
                " values (%s, true, true)",
                (a,),
            )
        d.one("update android_waitlist set exported_at = now() where email = %s", (addr[0],))
        assert d.one("select queue_waitlist_invites(interval '0')") == 1
        kind, out = welcome.play_invite_kind(welcome.OPTIN_PREFIX + "com.snoutbook.app"), []
        limits = {"per_hour": 1000, "per_day": 1000, "sleep": lambda _: None}
        while welcome.drain(d, lambda to, _: out.append(to), kind=kind, **limits):
            pass
        assert addr[0] in out and addr[1] not in out
        # The confirmation still queued for the invited address is dropped, not sent.
        confirm_to = (
            f"select {welcome.WAITLIST.address} from waitlist_emails w"
            " where w.waitlist_id = (select id from android_waitlist where email = %s)"
        )
        assert d.all(confirm_to, (addr[0],)) == [(None,)]
        assert d.all(confirm_to, (addr[1],)) == [(addr[1],)]
    finally:
        d.one("delete from android_waitlist where email = any(%s)", (addr,))
        d.close()
