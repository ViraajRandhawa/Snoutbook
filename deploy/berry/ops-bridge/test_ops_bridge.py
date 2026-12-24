"""The bridge against a local fake of the ops-alert function and a fake berry-alert."""

from __future__ import annotations

import http.server
import json
import pathlib
import sys
import threading
import time

import ops_bridge
import pytest

FAKE = """import json, sys
with open(sys.argv[1], 'a') as f:
    f.write(json.dumps([sys.argv[2:], sys.stdin.read()]) + '\\n')
"""


RAISE = ["raise", "snoutbook-bridge", "--source", "snoutbook-bridge", "--msg"]


class World:
    def __init__(self, tmp: pathlib.Path) -> None:
        self.status, self.body, self.asked = 200, b"", []
        self.log, self.state = tmp / "calls", tmp / "s" / "state.json"

    def answer(self, *alerts: tuple[str, str, str], events: dict | None = None, last: int = 7, **more: object) -> None:
        rows = [{"id": i, "key": k, "severity": s, "title": t, "count": 1} for i, (k, s, t) in enumerate(alerts)]
        self.body = json.dumps(
            {"alerts": rows, "open": len(rows), "events": events or {}, "last": last, **more}
        ).encode()

    def run(self, *argv: str) -> tuple[int, list]:
        """The exit code, and the calls berry-alert got in this run."""
        self.log.unlink(missing_ok=True)
        code = ops_bridge.main(list(argv))
        return code, [json.loads(x) for x in self.log.read_text().splitlines()] if self.log.exists() else []


@pytest.fixture
def world(tmp_path: pathlib.Path, monkeypatch: pytest.MonkeyPatch):
    w = World(tmp_path)

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_POST(self) -> None:
            w.asked.append((self.path, self.headers["x-ops-key"]))
            self.send_response(w.status)
            self.end_headers()
            self.wfile.write(w.body)

        def log_message(self, *_: object) -> None: ...

    server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    (tmp_path / "key").write_text("k-secret\n")
    (tmp_path / "fake.py").write_text(FAKE)
    monkeypatch.setattr(ops_bridge, "URL", f"http://127.0.0.1:{server.server_port}/ops-alert")
    monkeypatch.setattr(ops_bridge, "KEY_FILE", tmp_path / "key")
    monkeypatch.setattr(ops_bridge, "STATE", w.state)
    monkeypatch.setattr(ops_bridge, "BERRY_ALERT", [sys.executable, str(tmp_path / "fake.py"), str(w.log)])
    yield w
    server.shutdown()
    server.server_close()


def test_the_whole_list_goes_to_berry_alert(world: World) -> None:
    world.answer(("cap:db", "urgent", "Database at 91 %"), ("cron:x", "high", "Job x failed"), ("a", "info", "b"))
    assert world.run() == (
        0,
        [[
            ["sync", "snoutbook-db"],
            "snoutbook-db:now:cap:db\tDatabase at 91 %\nsnoutbook-db:you:cron:x\tJob x failed\nsnoutbook-db:fyi:a\tb\n",
        ]],
    )
    assert world.asked == [("/ops-alert?source=bridge", "k-secret")]


def test_solved_alerts_leave_the_list(world: World) -> None:
    world.answer()
    assert world.run() == (0, [[["sync", "snoutbook-db"], ""]])


def test_a_rise_to_urgent_keeps_the_first_key(world: World) -> None:
    world.answer(("cap:db", "high", "72 %"))
    world.run()
    world.answer(("cap:db", "urgent", "91 %"))
    for _ in range(2):
        assert world.run()[1][0][1] == "snoutbook-db:you:cap:db\t91 %\nsnoutbook-db:now:cap:db\t91 %\n"
    world.answer()
    world.run()
    world.answer(("cap:db", "urgent", "91 %"))
    assert world.run()[1][0][1] == "snoutbook-db:now:cap:db\t91 %\n"


def test_events_are_asked_for_once(world: World) -> None:
    world.answer(events={"app_error": 3}, last=41)
    assert world.run()[1][1] == [
        ["event", "snoutbook-event:app_error", "--source", "snoutbook-event", "--msg", "new crash reports from the app (3)"],
        "",
    ]
    world.run()
    assert [p for p, _ in world.asked] == ["/ops-alert?source=bridge", "/ops-alert?source=bridge&after=41"]


@pytest.mark.parametrize(
    ("status", "body"),
    [
        (500, b""), (503, b"{}"), (429, b""), (200, b"<html>log in to this Wi-Fi</html>"), (200, b"{}"), (200, b"[]"),
        (200, b'{"alerts":[]}'), (200, b'{"alerts":[{}],"open":1,"events":{},"last":1}'), (200, b""),
    ],
)
def test_no_real_answer_changes_nothing(world: World, capfd: pytest.CaptureFixture, status: int, body: bytes) -> None:
    world.status, world.body = status, body
    assert world.run() == (0, [])
    assert capfd.readouterr() == ("", "")
    state = json.loads(world.state.read_text())
    assert (state["after"], state["levels"]) == (None, {})


def test_offline_is_quiet(world: World, capfd: pytest.CaptureFixture, monkeypatch: pytest.MonkeyPatch) -> None:
    for url in ("http://127.0.0.1:9/x", "http://no-such-host.invalid/x"):
        monkeypatch.setattr(ops_bridge, "URL", url)
        assert world.run() == (0, [])
    assert capfd.readouterr() == ("", "")


def test_a_refused_key_shows_in_the_journal_without_the_key(world: World, capfd: pytest.CaptureFixture) -> None:
    world.status = 403
    assert world.run() == (1, [[RAISE + ["ops-alert answered 403"], ""]])
    err = capfd.readouterr().err
    assert "403" in err and "k-secret" not in err


def test_a_missing_key_file_is_told_too(world: World, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(ops_bridge, "KEY_FILE", world.log.parent / "nothing")
    assert world.run() == (1, [[RAISE + ["its key file is missing"], ""]])


def test_hours_without_a_good_answer_are_told_and_the_next_good_one_clears_it(
    world: World, monkeypatch: pytest.MonkeyPatch
) -> None:
    now = time.time()
    monkeypatch.setattr(ops_bridge.time, "time", lambda: now)
    world.answer(("a", "high", "b"), last=5)
    world.run()
    good, world.status = world.body, 500
    for hours, calls in ((0, 0), (2.9, 0), (3, 1), (3.1, 1)):
        monkeypatch.setattr(ops_bridge.time, "time", lambda h=hours: now + h * 3600)
        code, got = world.run()
        assert (code, len(got)) == (0, calls)
    assert got[0][0][:-1] == RAISE and got[0][0][-1].startswith("no good answer since ")
    state = json.loads(world.state.read_text())
    assert state == {"after": 5, "levels": {"a": ["you"]}, "bad": now}
    world.status, world.body = 200, good
    assert [c[0] for c in world.run()[1]] == [["sync", "snoutbook-db"], ["clear", "snoutbook-bridge"]]
    assert [c[0] for c in world.run()[1]] == [["sync", "snoutbook-db"]]
    world.status = 500
    assert world.run() == (0, [])  # a new failure starts a new count


def test_a_quiet_run_does_not_write_the_state(world: World) -> None:
    world.answer(("a", "high", "b"))
    world.run()
    before = world.state.stat().st_ino
    world.run()
    assert world.state.stat().st_ino == before


def test_when_berry_alert_fails_the_next_run_hands_over_the_same(world: World, monkeypatch: pytest.MonkeyPatch) -> None:
    world.answer(events={"crash": 1}, last=9)
    works = ops_bridge.BERRY_ALERT
    monkeypatch.setattr(ops_bridge, "BERRY_ALERT", ["false"])
    assert world.run()[0] == 1 and not world.state.exists()
    monkeypatch.setattr(ops_bridge, "BERRY_ALERT", works)
    assert len(world.run()[1]) == 2


def test_nothing_personal_and_nothing_that_breaks_the_list(world: World) -> None:
    world.answer(("Odd key\tx", "high", "mail from a.b@example.com\nsnoutbook-db:now:fake\tboo"))
    text = world.run()[1][0][1]
    assert text == "snoutbook-db:you:odd_key_x\tmail from <address> snoutbook-db:now:fake boo\n"


def test_what_berry_tells_itself_is_left_out(world: World) -> None:
    world.answer(("watch:down:ai", "urgent", "x"), ("berry:ai-shed", "high", "x"), ("watch:down:site", "urgent", "y"))
    assert world.run()[1][0][1] == "snoutbook-db:now:watch:down:site\ty\n"


def test_more_than_fit_says_so(world: World) -> None:
    world.answer(("a", "high", "b"), open=80)
    assert "80 alerts are open, only the first 1 are sent" in world.run()[1][0][1]


def test_dry_run_only_prints(world: World, capfd: pytest.CaptureFixture) -> None:
    world.answer(("a", "high", "b"), events={"crash": 2})
    assert world.run("--dry") == (0, []) and not world.state.exists()
    assert "snoutbook-db:you:a\tb" in capfd.readouterr().out
