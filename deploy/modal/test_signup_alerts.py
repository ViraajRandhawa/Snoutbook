"""signup_alerts on the in-memory Firestore."""

from __future__ import annotations

import datetime as dt

import pytest
from report_alerts import MAX_PER_EMAIL
from signup_alerts import send_signups
from test_purge_deleted import FakeDB
from test_report_alerts import Outbox

NOW = dt.datetime(2026, 12, 9, 12, 0, tzinfo=dt.timezone.utc)
STATE = "ops/signup_alerts"
MINUTE = dt.timedelta(minutes=1)


def _db() -> FakeDB:
    db = FakeDB()
    db.put(STATE, since=NOW - 30 * MINUTE)
    db.put("users/old", displayName="Old", createdAt=NOW - 60 * MINUTE)
    return db


def run(db: FakeDB, box: Outbox, *, dry_run: bool = False, how: str | None = "Google") -> int:
    return send_signups(db, box, now=NOW, dry_run=dry_run, method=lambda _: how,
                        log=lambda _: None)


def test_first_run_sets_the_watermark_and_sends_nothing() -> None:
    db, box = _db(), Outbox()
    del db.docs[STATE]
    assert run(db, box) == 0
    assert box.mails == []
    assert db.docs[STATE]["since"] == NOW


def test_one_signup_then_nothing_more() -> None:
    db, box = _db(), Outbox()
    db.put("users/u-secret", displayName="Asha\nRao", createdAt=NOW - 5 * MINUTE)
    assert run(db, box) == 1
    subject, text, _ = box.mails[0]
    assert subject == "New Snoutbook signup"
    assert "17:25 IST: someone, signed in with Google, no dog added yet" in text
    assert "Asha" not in subject + text  # no names (privacy policy § 9.3)
    assert "Users in total: 2" in text
    assert "u-secret" not in text
    assert db.docs[STATE]["since"] == NOW - 5 * MINUTE
    assert run(db, box) == 0
    assert len(box.mails) == 1


def test_several_signups_go_in_one_email() -> None:
    db, box = _db(), Outbox()
    db.put("users/a", displayName=None, createdAt=NOW - 9 * MINUTE)
    db.put("users/b", displayName="Ben", createdAt=NOW - 8 * MINUTE)
    db.put("dogs/d1", registeredBy="b")
    assert run(db, box, how=None) == 2
    subject, text, _ = box.mails[0]
    assert subject == "2 new Snoutbook signups"
    assert "someone, no dog added yet" in text
    assert "someone, has added a dog" in text and "Ben" not in text
    assert "signed in with" not in text


def test_a_failed_send_keeps_the_watermark() -> None:
    db = _db()
    db.put("users/a", displayName="A", createdAt=NOW - MINUTE)
    with pytest.raises(RuntimeError):
        run(db, Outbox(fail=True))
    assert db.docs[STATE]["since"] == NOW - 30 * MINUTE
    assert run(db, Outbox()) == 1


def test_a_big_batch_carries_over() -> None:
    db, box = _db(), Outbox()
    for i in range(MAX_PER_EMAIL + 3):
        db.put(f"users/n{i:03}", displayName="N",
               createdAt=NOW - 20 * MINUTE + dt.timedelta(seconds=i))
    assert run(db, box) == MAX_PER_EMAIL
    assert run(db, box) == 3


def test_dry_run_sends_nothing_and_keeps_the_watermark() -> None:
    db, box = _db(), Outbox()
    db.put("users/a", displayName="A", createdAt=NOW - MINUTE)
    assert run(db, box, dry_run=True) == 1
    assert box.mails == []
    assert db.docs[STATE]["since"] == NOW - 30 * MINUTE
