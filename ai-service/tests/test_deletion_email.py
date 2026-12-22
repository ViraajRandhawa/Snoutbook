from __future__ import annotations

from typing import Any

from app.admin.supa import welcome
from app.mail import layout
from app.mail.messages import account_deleted


class _FakeDb:
    def __init__(self, claimed: list[tuple[str, str | None]]) -> None:
        self._claimed = list(claimed)
        self.queries: list[tuple[str, tuple[Any, ...]]] = []

    def all(self, sql: str, params: tuple[Any, ...] = ()) -> list[tuple[Any, ...]]:
        self.queries.append((sql, params))
        if "from (" in sql:  # room()
            return [(0, 0)]
        if self._claimed:
            return [self._claimed.pop(0)]
        return []

    def one(self, sql: str, params: tuple[Any, ...] = ()) -> None:
        self.queries.append((sql, params))


def test_account_deleted_email_renders_html_and_text() -> None:
    mail = account_deleted("asha@example.com")
    html = layout.html(mail)
    text = layout.text(mail)
    assert "deleted" in mail.subject.lower()
    assert "asha@example.com" in html
    assert "asha@example.com" in text
    assert "privacy@snoutbook.in" in text
    assert "Your account is deleted." in html


def test_drain_clears_deletion_emails_older_than_7_days() -> None:
    db = _FakeDb([])
    sent = welcome.drain(
        db,  # type: ignore[arg-type]
        lambda to, key: None,
        per_hour=10,
        per_day=100,
        kind=welcome.DELETION,
    )
    assert sent == 0
    purge_sql = db.queries[0][0]
    assert "update deletion_emails set email = null" in purge_sql
    assert "queued_at < now() - interval '7 days'" in purge_sql


def test_drain_clears_email_when_giving_up_at_max_attempts() -> None:
    db = _FakeDb([("42", "gone@example.com")])

    def fail(to: str, key: str) -> None:
        raise RuntimeError("smtp down")

    sent = welcome.drain(
        db,  # type: ignore[arg-type]
        fail,
        per_hour=10,
        per_day=100,
        kind=welcome.DELETION,
    )
    assert sent == 0
    # Not the last query: drain goes on to claim the next row.
    update_sql, params = next(q for q in db.queries if "set last_error" in q[0])
    assert "update deletion_emails set last_error" in update_sql
    assert "email = case when %s or attempts >= %s then null else email end" in update_sql
    assert params[2] == welcome.MAX_ATTEMPTS
    assert params[4] == welcome.MAX_ATTEMPTS
    assert params[5] == "42"
