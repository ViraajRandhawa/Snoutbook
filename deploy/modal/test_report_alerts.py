"""report_alerts on the in-memory Firestore: who gets an email, what it says, and what
it must never say."""

from __future__ import annotations

import datetime as dt

import pytest
from report_alerts import LOOKBACK, MARKERS, MAX_PER_EMAIL, compose, resend_sender, send_alerts
from test_purge_deleted import FakeDB

NOW = dt.datetime(2026, 11, 21, 12, 0, tzinfo=dt.timezone.utc)
SECRET_TEXT = "Moti, near the tea stall by Lodhi Road"


def _report(db: FakeDB, rid: str, *, ago: dt.timedelta = dt.timedelta(minutes=5),
            target: str = "comment", reason: str = "harassment") -> None:
    data = dict(targetType=target, dogId="dog1", bodySnapshot=SECRET_TEXT,
                reason=reason, reporterId="u-reporter", authorId="u-author",
                createdAt=NOW - ago, expireAt=NOW + dt.timedelta(days=358))
    if target == "comment":
        data["commentId"] = "c9"
    db.put(f"reports/{rid}", **data)


class Outbox:
    def __init__(self, fail: bool = False) -> None:
        self.mails: list[tuple[str, str, str]] = []
        self.fail = fail

    def __call__(self, subject: str, text: str, key: str) -> None:
        if self.fail:
            raise RuntimeError("Resend 403")
        self.mails.append((subject, text, key))


def run(db: FakeDB, box: Outbox, *, dry_run: bool = False, now: dt.datetime = NOW):
    return send_alerts(db, box, project_id="pawid-app-dev2", now=now,
                       dry_run=dry_run, log=lambda _: None)


def test_one_email_lists_every_new_report_and_marks_them() -> None:
    db, box = FakeDB(), Outbox()
    _report(db, "r1", reason="spam")
    _report(db, "r2", target="dog", reason="spam")
    _report(db, "r3")
    out = run(db, box)
    assert out.sent == ["r1", "r2", "r3"]
    subject, text, _ = box.mails[0]
    assert len(box.mails) == 1
    assert subject == "Snoutbook: 3 new reports (2 spam, harassment)"
    assert "on a comment (dog dog1, comment c9)" in text
    assert "on a dog (dog dog1)" in text
    assert "~2Freports~2Fr2" in text
    assert "17:25 IST" in text
    for rid in ("r1", "r2", "r3"):
        assert db.docs[f"{MARKERS}/{rid}"]["sentAt"] == NOW


def test_the_email_carries_no_content_and_no_people() -> None:
    db, box = FakeDB(), Outbox()
    _report(db, "r1")
    run(db, box)
    subject, text, _ = box.mails[0]
    for leak in (SECRET_TEXT, "Lodhi", "u-reporter", "u-author"):
        assert leak not in subject + text


def test_the_next_run_sends_nothing_new() -> None:
    db, box = FakeDB(), Outbox()
    _report(db, "r1")
    run(db, box)
    out = run(db, box, now=NOW + dt.timedelta(minutes=30))
    assert len(box.mails) == 1
    assert (out.found, out.already, out.sent) == (1, 1, [])


def test_a_later_report_gets_its_own_email() -> None:
    db, box = FakeDB(), Outbox()
    _report(db, "r1")
    run(db, box)
    _report(db, "r2", ago=dt.timedelta(minutes=-20))
    run(db, box, now=NOW + dt.timedelta(minutes=30))
    assert [m[0] for m in box.mails] == [
        "Snoutbook: 1 new report (harassment)",
        "Snoutbook: 1 new report (harassment)",
    ]
    assert "r2" in box.mails[1][1] and "r1" not in box.mails[1][1]


def test_a_failed_send_writes_no_marker_so_the_next_run_retries() -> None:
    db = FakeDB()
    _report(db, "r1")
    with pytest.raises(RuntimeError):
        run(db, Outbox(fail=True))
    assert f"{MARKERS}/r1" not in db.docs
    box = Outbox()
    run(db, box)
    assert len(box.mails) == 1


def test_the_same_reports_give_the_same_idempotency_key() -> None:
    a, b = FakeDB(), FakeDB()
    for db in (a, b):
        _report(db, "r1")
    box_a, box_b = Outbox(), Outbox()
    run(a, box_a)
    run(b, box_b)
    assert box_a.mails[0][2] == box_b.mails[0][2]
    _report(b, "r2")
    b.docs.pop(f"{MARKERS}/r1")
    run(b, box_b)
    assert box_b.mails[1][2] != box_a.mails[0][2]


def test_dry_run_sends_and_marks_nothing() -> None:
    db, box = FakeDB(), Outbox()
    _report(db, "r1")
    out = run(db, box, dry_run=True)
    assert out.sent == ["r1"] and box.mails == []
    assert f"{MARKERS}/r1" not in db.docs


def test_reports_older_than_the_lookback_are_left_to_the_console() -> None:
    db, box = FakeDB(), Outbox()
    _report(db, "old", ago=LOOKBACK + dt.timedelta(minutes=1))
    out = run(db, box)
    assert box.mails == [] and out.found == 0


def test_a_flood_is_split_across_runs() -> None:
    db, box = FakeDB(), Outbox()
    for i in range(MAX_PER_EMAIL + 3):
        _report(db, f"r{i:03d}", ago=dt.timedelta(minutes=60 - i % 60))
    run(db, box)
    run(db, box)
    assert len(box.mails) == 2
    assert box.mails[1][0].startswith("Snoutbook: 3 new reports")


def test_a_report_with_missing_fields_still_alerts() -> None:
    db, box = FakeDB(), Outbox()
    db.put("reports/odd", createdAt=NOW)
    run(db, box)
    assert "?" in box.mails[0][1]


def test_compose_singular() -> None:
    subject, _ = compose([("r", {"reason": "hate", "targetType": "dog", "dogId": "d"})], "p")
    assert subject == "Snoutbook: 1 new report (hate)"


def test_the_sender_refuses_missing_settings() -> None:
    with pytest.raises(ValueError):
        resend_sender("", "noreply@snoutbook.in", "reports@snoutbook.in")


# --- one account filing many (no rules cap until an app build, sb23 S7) ----------


def test_many_reports_from_one_account_get_a_warning_line_without_naming_it() -> None:
    db, box = FakeDB(), Outbox()
    for i in range(5):
        _report(db, f"r{i}", ago=dt.timedelta(minutes=10 - i))
    run(db, box)
    _, text, _ = box.mails[0]
    assert "5 of these came from one account" in text
    assert "u-reporter" not in text


def test_reports_from_different_accounts_get_no_warning() -> None:
    db, box = FakeDB(), Outbox()
    for i in range(6):
        _report(db, f"r{i}", ago=dt.timedelta(minutes=10 - i))
        db.docs[f"reports/r{i}"]["reporterId"] = f"u{i % 2}"
    run(db, box)
    _, text, _ = box.mails[0]
    assert "came from one account" not in text
