"""What is deleted, what is kept and when the alert rings, on a scratch folder with no project."""

from __future__ import annotations

import contextlib
import datetime
import fcntl
import hashlib
import http.client
import io
import json
import pathlib
import subprocess
import urllib.error
from collections.abc import Callable

import pytest
import supabase_backup as b

UID = "00000000-0000-4000-8000-00000000000"


@pytest.fixture
def dest(tmp_path: pathlib.Path, monkeypatch: pytest.MonkeyPatch) -> pathlib.Path:
    monkeypatch.setattr(b, "DEST", tmp_path)
    (tmp_path / "db").mkdir()
    (tmp_path / "photos").mkdir()
    return tmp_path


def copy(dest: pathlib.Path, days: float, photos: str, good: bool = True) -> pathlib.Path:
    at = datetime.datetime.now(datetime.UTC) - datetime.timedelta(days=days)
    c = dest / "db" / at.strftime("%Y%m%dT%H%M%SZ")
    c.mkdir()
    rows = [{"id": UID + n, "version": "v1"} for n in photos]
    (c / "photos.jsonl").write_text("".join(json.dumps(r) + "\n" for r in rows))
    for n in photos:
        (dest / "photos" / f"{UID}{n}.v1").write_bytes(b"x")
    if good:
        (c / "meta.json").write_text("{}")
    return c


def answers(accounts: list[str]) -> Callable[..., None]:
    return lambda box, *_a: (box / "next.part").write_text(json.dumps({"accounts": accounts})) and None


def files(dest: pathlib.Path) -> str:
    return "".join(sorted(f.name[35] for f in (dest / "photos").iterdir()))


def test_a_photo_deleted_live_goes_with_the_last_copy_that_lists_it(dest: pathlib.Path) -> None:
    old, new = copy(dest, 13.5, "12"), copy(dest, 0, "23")
    b.prune()
    assert (old.exists(), new.exists(), files(dest)) == (False, True, "23")


def test_a_copy_inside_the_days_keeps_its_photos(dest: pathlib.Path) -> None:
    old = copy(dest, 12.5, "12")
    copy(dest, 0, "23")
    b.prune()
    assert old.exists()
    assert files(dest) == "123"


def test_the_newest_good_copy_is_never_deleted(dest: pathlib.Path) -> None:
    only = copy(dest, 40, "1")
    copy(dest, 0, "2", good=False)
    b.prune()
    assert only.exists()
    assert "1" in files(dest)


def test_nothing_is_deleted_without_a_good_copy(dest: pathlib.Path) -> None:
    copy(dest, 20, "1", good=False)
    b.prune()
    assert files(dest) == "1"


@pytest.mark.parametrize(("days", "good", "verb"), [(1.4, True, "clear"), (1.6, True, "raise"), (0, False, "raise")])
def test_alert(dest: pathlib.Path, monkeypatch: pytest.MonkeyPatch, days: float, good: bool, verb: str) -> None:
    copy(dest, days, "1", good=good)
    said: list[list[str]] = []

    monkeypatch.setattr(b, "live_sql", answers(["a"]))
    monkeypatch.setattr(b.subprocess, "run", lambda a, **_k: said.append(a))
    b.watch()
    assert [a[len(b.BERRY_ALERT)] for a in said] == [verb]
    assert len(list((dest / "ids").glob("*Z.json"))) == 1


def test_a_data_loss_does_not_replace_the_list_from_before(dest: pathlib.Path, monkeypatch: pytest.MonkeyPatch) -> None:
    now = iter(f"20261225T{h}0000Z" for h in range(10, 20))
    monkeypatch.setattr(b, "stamp_now", lambda: next(now))
    for accounts in (["a", "b"], ["a", "b"], []):
        monkeypatch.setattr(b, "live_sql", answers(accounts))
        b.list_ids()
    lists = sorted((dest / "ids").iterdir())
    assert [json.loads(x.read_text())["accounts"] for x in lists] == [["a", "b"], []]


def test_old_lists_go_but_the_one_still_true_at_the_oldest_copy_stays(dest: pathlib.Path) -> None:
    copy(dest, 0, "1")
    (dest / "ids").mkdir()
    for days in (30, 20, 2):
        at = datetime.datetime.now(datetime.UTC) - datetime.timedelta(days=days)
        (dest / "ids" / at.strftime("%Y%m%dT%H%M%SZ.json")).write_text(str(days))
    b.prune()
    assert sorted(x.read_text() for x in (dest / "ids").iterdir()) == ["2", "20"]


def test_a_project_that_hangs_still_rings_the_alert(dest: pathlib.Path, monkeypatch: pytest.MonkeyPatch) -> None:
    said: list[list[str]] = []

    def hangs(*_a: object) -> None:
        raise subprocess.TimeoutExpired("docker", 120)

    monkeypatch.setattr(b, "live_sql", hangs)
    monkeypatch.setattr(b.subprocess, "run", lambda a, **_k: said.append(a))
    b.watch()
    assert [a[len(b.BERRY_ALERT)] for a in said] == ["raise"]


def test_two_backups_do_not_run_at_once(dest: pathlib.Path, monkeypatch: pytest.MonkeyPatch) -> None:
    with (dest / "lock").open("w") as other:
        fcntl.flock(other, fcntl.LOCK_EX)
        with pytest.raises(SystemExit), b.alone():
            pytest.fail("ran next to another one")


@pytest.mark.parametrize(("newest", "how", "goes"), [
    (14, 1, True),  # the counts were wrong
    (14, SystemExit("pg_dump failed"), True),
    (14, SystemExit(143), False),  # stopped: a player joined
    (0.1, "not asked for a new one", True),  # one was made by hand in the evening
])
def test_old_copies_go_even_when_no_new_one_comes(
    dest: pathlib.Path, monkeypatch: pytest.MonkeyPatch, newest: float, how: object, goes: bool
) -> None:
    def dump() -> object:
        if isinstance(how, SystemExit):
            raise how
        assert how == 1
        return how

    old, new = copy(dest, 15, "1"), copy(dest, newest, "2")
    monkeypatch.setattr(b, "dump", dump)
    monkeypatch.setattr(b, "offsite", lambda: 0)
    with contextlib.suppress(SystemExit):
        b.job()
    assert (old.exists(), new.exists()) == (not goes, True)


@pytest.mark.parametrize(("hours", "dumps"), [(1, 0), (20, 1)])
def test_drive_being_away_makes_no_second_copy(
    dest: pathlib.Path, monkeypatch: pytest.MonkeyPatch, hours: int, dumps: int
) -> None:
    copy(dest, hours / 24, "1")
    ran: list[str] = []
    monkeypatch.setattr(b, "nightly", lambda: ran.append("dump") or 0)
    monkeypatch.setattr(b, "offsite", lambda: ran.append("drive") or 1)
    assert b.job() == 1
    assert ran == ["dump"] * dumps + ["drive"]


def test_the_project_being_away_does_not_stop_the_drive_part(dest: pathlib.Path, monkeypatch: pytest.MonkeyPatch) -> None:
    def away() -> int:
        raise SystemExit("pg_dump failed")

    ran: list[str] = []
    monkeypatch.setattr(b, "nightly", away)
    monkeypatch.setattr(b, "offsite", lambda: ran.append("drive") or 0)
    assert (b.job(), ran) == (1, ["drive"])


def photo(data: bytes) -> dict:
    return {"id": UID + "1", "version": "v1", "bucket": "x", "name": "y", "size": len(data),
            "etag": hashlib.md5(data).hexdigest()}  # noqa: S324


def test_a_photo_the_card_damaged_is_fetched_again(dest: pathlib.Path, monkeypatch: pytest.MonkeyPatch) -> None:
    o = photo(b"abc")
    b.photo_file(o).write_bytes(b"")
    monkeypatch.setattr(b.urllib.request, "urlopen", lambda *_a, **_k: io.BytesIO(b"abc"))
    assert [b.fetch_photo("http://x", "k", o) for _ in range(2)] == ["new", "kept"]
    assert b.photo_file(o).read_bytes() == b"abc"


def test_a_download_cut_off_halfway_is_tried_again(dest: pathlib.Path, monkeypatch: pytest.MonkeyPatch) -> None:
    class Cut(io.BytesIO):
        def read(self, *_a: object) -> bytes:
            raise http.client.IncompleteRead(b"a")

    answers = iter([Cut(), io.BytesIO(b"abc")])
    monkeypatch.setattr(b.urllib.request, "urlopen", lambda *_a, **_k: next(answers))
    monkeypatch.setattr(b.time, "sleep", lambda _s: None)
    assert b.fetch_photo("http://x", "k", photo(b"abc")) == "new"


@pytest.mark.parametrize(("code", "body", "want"), [
    (400, b'{"statusCode":"404","error":"not_found","message":"Object not found"}', "gone"),
    (400, b'{"statusCode":"403","error":"Unauthorized","message":"Invalid token"}', "failed"),
    (404, b"<html>", "failed"),
])
def test_only_a_deleted_photo_may_be_missing(
    dest: pathlib.Path, monkeypatch: pytest.MonkeyPatch, code: int, body: bytes, want: str
) -> None:
    def refuse(*_a: object, **_k: object) -> None:
        raise urllib.error.HTTPError("http://x", code, "no", None, io.BytesIO(body))  # type: ignore[arg-type]

    monkeypatch.setattr(b.urllib.request, "urlopen", refuse)
    monkeypatch.setattr(b.time, "sleep", lambda _s: None)
    assert b.fetch_photo("http://x", "k", photo(b"abc")) == want


def test_a_damaged_photo_is_not_sound() -> None:
    o = {"size": 3, "etag": '"' + hashlib.md5(b"abc").hexdigest() + '"'}  # noqa: S324
    assert [b.sound(o, d) for d in (b"abc", b"abd", b"ab")] == [True, False, False]


@pytest.mark.parametrize("bad", [{"id": "../../x", "version": "v"}, {"id": UID + "1", "version": "../v"}])
def test_a_file_name_can_not_leave_the_folder(bad: dict) -> None:
    with pytest.raises(SystemExit):
        b.photo_file(bad)
