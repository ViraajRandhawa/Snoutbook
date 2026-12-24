"""The welcome sender: what goes to Resend, and what each answer does to the queue."""

from __future__ import annotations

from typing import Any

import pytest

from app.admin.supa import welcome


class Queue:
    """Stands in for Db: answers ``room`` and ``claim``, records the writes."""

    def __init__(self, due: list[tuple[str, str | None]], sent: tuple[int, int] = (0, 0)) -> None:
        self.due, self.sent = list(due), sent
        self.writes: list[tuple[str, Any]] = []

    def all(self, sql: str, params: Any = ()) -> list[tuple[Any, ...]]:  # noqa: ANN401
        if sql.startswith("select count(*) filter"):
            return [self.sent]
        return [self.due.pop(0)] if self.due else []

    def one(self, sql: str, params: Any = ()) -> None:  # noqa: ANN401
        self.writes.append((sql, params))


def run(q: Queue, send: welcome.Send, **limits: Any) -> int:  # noqa: ANN401
    limits = {"per_hour": 30, "per_day": 60, **limits}
    return welcome.drain(q, send, sleep=lambda _: None, **limits)  # type: ignore[arg-type]


def test_sends_and_records_each_with_a_per_user_key() -> None:
    out: list[tuple[str, str]] = []
    q = Queue([("u1", "a@example.com"), ("u2", "b@example.com")])
    assert run(q, lambda to, key: out.append((to, key))) == 2
    assert out == [("a@example.com", "welcome-u1"), ("b@example.com", "welcome-u2")]
    assert [p for s, p in q.writes if "set sent_at" in s] == [("u1",), ("u2",)]


@pytest.mark.parametrize(
    ("sent", "room"), [((30, 30), 0), ((0, 60), 0), ((0, 59), 1), ((29, 29), 1)]
)
def test_the_limits_hold(sent: tuple[int, int], room: int) -> None:
    q = Queue([("u1", "a@example.com"), ("u2", "b@example.com")], sent=sent)
    assert run(q, lambda *_: None) == room


def test_a_deletion_mail_may_go_further_than_the_others() -> None:
    q = Queue([("1", "a@example.com")], sent=(0, 79))
    assert run(q, lambda *_: None, kind=welcome.DELETION) == 1
    q = Queue([("1", "a@example.com")], sent=(0, 80))
    assert run(q, lambda *_: None, kind=welcome.DELETION) == 0


def test_resends_own_count_wins_when_it_is_higher() -> None:
    today = welcome.Day()
    due = [(f"u{i}", "a@example.com") for i in range(5)]
    # The database knows of 10, Resend has counted 59, then 60: one more went, then stop.
    counts = iter([59, 60])
    assert run(Queue(due, sent=(0, 10)), lambda *_: next(counts), today=today) == 2
    # The next round remembers the 48 the database can't see.
    assert run(Queue(due, sent=(2, 12)), lambda *_: pytest.fail("sent"), today=today) == 0


def test_a_new_day_starts_from_the_database(monkeypatch: pytest.MonkeyPatch) -> None:
    today = welcome.Day()
    monkeypatch.setattr(welcome, "_utc_date", lambda: "2026-12-24")
    today.learn(90, 10)
    assert today.unseen() == 80
    monkeypatch.setattr(welcome, "_utc_date", lambda: "2026-12-25")
    assert today.unseen() == 0


def test_a_rate_limit_stops_the_round_without_using_an_attempt() -> None:
    def send(*_: str) -> None:
        raise welcome.RateLimited("Resend 429")

    q = Queue([("u1", "a@example.com"), ("u2", "b@example.com")])
    assert run(q, send) == 0
    assert len(q.due) == 1
    assert "attempts - 1" in q.writes[0][0]


@pytest.mark.parametrize(("error", "final"), [(welcome.Rejected, True), (RuntimeError, False)])
def test_a_failure_is_noted_and_the_next_still_goes(error: type[Exception], final: bool) -> None:
    def send(to: str, _: str) -> None:
        if to == "a@example.com":
            raise error("no")

    q = Queue([("u1", "a@example.com"), ("u2", "b@example.com")])
    assert run(q, send) == 1
    assert q.writes[0][1][1] is final


def test_an_account_without_an_address_is_dropped() -> None:
    q = Queue([("u1", None)])
    assert run(q, lambda *_: pytest.fail("sent")) == 0
    assert q.writes[0][0].startswith("delete from welcome_emails")


class Reply:
    def __init__(self, status_code: int, text: str = "", used: str | None = None) -> None:
        self.status_code, self.text = status_code, text
        self.headers = {} if used is None else {"x-resend-daily-quota": used}


class Http:
    def __init__(self, reply: Reply) -> None:
        self.reply = reply
        self.calls: list[dict[str, Any]] = []

    def post(self, url: str, **kw: Any) -> Reply:  # noqa: ANN401
        self.calls.append(kw)
        return self.reply


def test_what_resend_gets() -> None:
    http = Http(Reply(200))
    welcome.resend_welcome("secret", client=http)("a@example.com", "welcome-u1")
    body = http.calls[0]["json"]
    assert body["from"] == "Snoutbook <no-reply@snoutbook.in>"
    assert body["to"] == ["a@example.com"]
    assert body["reply_to"] == "support@snoutbook.in"
    assert body["html"] and body["text"]
    assert http.calls[0]["headers"]["Idempotency-Key"] == "welcome-u1"


@pytest.mark.parametrize(("header", "used"), [("61", 61), (None, None), ("", None), ("n/a", None)])
def test_resends_count_of_the_day(header: str | None, used: int | None) -> None:
    send = welcome.resend_welcome("secret", client=Http(Reply(200, used=header)))
    assert send("a@example.com", "k") == used


@pytest.mark.parametrize(
    ("status", "error"),
    [(429, welcome.RateLimited), (422, welcome.Rejected), (500, RuntimeError)],
)
def test_resend_errors_hide_the_address_and_the_key(status: int, error: type[Exception]) -> None:
    send = welcome.resend_welcome("secret", client=Http(Reply(status, "bad a@example.com")))
    with pytest.raises(error) as e:
        send("a@example.com", "k")
    assert "a@example.com" not in str(e.value) and "secret" not in str(e.value)


def test_an_already_accepted_key_counts_as_sent() -> None:
    reply = Reply(409, '{"name":"invalid_idempotent_request"}')
    welcome.resend_welcome("secret", client=Http(reply))("a@example.com", "k")


def test_waitlist_queue_and_key() -> None:
    out: list[tuple[str, str]] = []
    q = Queue([("7", "a@example.com"), ("8", None)])
    assert run(q, lambda to, key: out.append((to, key)), kind=welcome.WAITLIST) == 1
    ((to, key),) = out
    assert to == "a@example.com" and key.startswith("waitlist-") and "@" not in key
    assert [s for s, _ in q.writes] == [
        "update waitlist_emails set sent_at = now(), last_error = null where waitlist_id = %s",
        "delete from waitlist_emails where waitlist_id = %s and sent_at is null",
    ]


def test_waitlist_key_is_per_address_not_per_row() -> None:
    k = welcome.WAITLIST.idem
    assert k("1", "a@example.com") == k("2", "a@example.com") != k("1", "b@example.com")


def test_what_resend_gets_for_the_waitlist() -> None:
    http = Http(Reply(200))
    welcome.resend("secret", welcome.WAITLIST.build, client=http)("a@example.com", "k")
    body = http.calls[0]["json"]
    assert body["subject"] == "You're on the Snoutbook Android beta list"
    assert body["to"] == ["a@example.com"] and "android#leave" in body["text"]


OPTIN = "https://play.google.com/apps/testing/com.snoutbook.app"


@pytest.mark.parametrize(
    "url",
    [
        "",
        "https://play.google.com/apps/testing/",
        "http://play.google.com/apps/testing/com.snoutbook.app",
        "https://play.google.com/store/apps/details?id=com.snoutbook.app",
        "https://evil.example/apps/testing/com.snoutbook.app",
        OPTIN + '"><script>',
    ],
)
def test_only_a_play_optin_link_is_mailed(url: str) -> None:
    with pytest.raises(ValueError):
        welcome.play_invite_kind(url)


def test_invite_queue_key_and_email() -> None:
    kind = welcome.play_invite_kind(f"  {OPTIN} ")
    out: list[tuple[str, str]] = []
    q = Queue([("7", "a@example.com")])
    assert run(q, lambda to, key: out.append((to, key)), kind=kind) == 1
    ((to, key),) = out
    assert to == "a@example.com" and key.startswith("invite-") and "@" not in key
    assert key != welcome.WAITLIST.idem("7", to)
    assert q.writes[0][0].startswith("update waitlist_invites set sent_at")
    http = Http(Reply(200))
    welcome.resend("secret", kind.build, client=http)("a@example.com", "k")
    body = http.calls[0]["json"]
    assert body["subject"] == "The Snoutbook Android test is open"
    assert OPTIN in body["text"] and OPTIN in body["html"] and "android#leave" in body["text"]


def test_the_limits_count_every_kind() -> None:
    q = Queue([], sent=(0, 0))
    seen: list[str] = []
    q.all = lambda sql, params=(): seen.append(sql) or [(0, 0)]  # type: ignore[method-assign]
    welcome.sent(q)  # type: ignore[arg-type]
    assert all(t in seen[0] for t in welcome.TABLES)
    assert "confirmation_sent_at" in seen[0]


class Settings:
    resend_key_file = ""
    welcome_emails = True
    waitlist_emails = True
    welcome_per_hour = 30
    welcome_per_day = 60

    def __init__(self, invites: bool, url: str) -> None:
        self.play_invites, self.snoutbook_play_optin_url = invites, url


@pytest.mark.parametrize(
    ("invites", "url", "kinds"),
    [
        (False, OPTIN, ["deletion", "welcome", "waitlist"]),
        (True, OPTIN, ["deletion", "welcome", "invite", "waitlist"]),
        (True, "https://example.com/x", ["deletion", "welcome", "waitlist"]),
    ],
)
def test_the_worker_sends_invites_only_when_on_and_never_queues_them(
    monkeypatch: pytest.MonkeyPatch, invites: bool, url: str, kinds: list[str]
) -> None:
    monkeypatch.setattr(welcome, "read_secret", lambda *_: "secret")
    calls: list[str] = []
    monkeypatch.setattr(welcome, "drain", lambda db, send, kind, **_: calls.append(kind.name) or 0)

    class Db:
        def one(self, sql: str, params: Any = ()) -> int:  # noqa: ANN401
            calls.append(sql)
            return 0

    welcome.from_settings(Settings(invites, url), Db()).round()
    assert calls == kinds  # only invite-waitlist --send queues, after the upload


def test_export_writes_one_address_a_line() -> None:
    import io

    q = Queue([])
    q.all = lambda sql, params=(): [("a@example.com",), ("b@example.com",)]  # type: ignore[method-assign]
    out = io.StringIO()
    assert welcome.export(q, out) == 2  # type: ignore[arg-type]
    assert out.getvalue() == "a@example.com\nb@example.com\n"


@pytest.mark.parametrize(
    ("url", "argv", "code"),
    [
        ("https://example.com/x", ["status"], 0),  # a bad link stops only the invite jobs
        ("https://example.com/x", ["invite-waitlist"], 2),
        ("", ["invite-waitlist", "--send"], 2),  # nothing queued that could never be sent
    ],
)
def test_the_cli_refuses_only_invite_jobs_without_a_good_link(
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
    url: str,
    argv: list[str],
    code: int,
) -> None:
    import app.admin.supa as supa
    import app.config as config

    s = Settings(True, url)
    monkeypatch.setattr(config, "get_settings", lambda: s)
    sql: list[str] = []

    class Db:
        def one(self, q: str, params: Any = ()) -> int:  # noqa: ANN401
            sql.append(q)
            return 0

        def all(self, q: str, params: Any = ()) -> list[tuple[int, ...]]:  # noqa: ANN401
            return [(0, 7)] if "auth.users u cross join" in q else [(0, 0, 0)]

    monkeypatch.setattr(supa, "shared", lambda _s: (Db(), None))
    assert welcome.main(argv) == code
    assert not any("queue_waitlist_invites" in q for q in sql)
    if argv == ["status"]:
        assert "at least 7; ours stop at 60" in capsys.readouterr().out
