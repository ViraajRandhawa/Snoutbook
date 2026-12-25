"""What is deleted, what is kept and when the alert rings, on a scratch folder with no project."""

from __future__ import annotations

import datetime
import hashlib
import json
import pathlib
import subprocess
import time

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

    def ids(work: pathlib.Path, _sql: str) -> None:
        (work / "live-ids.part").write_text(json.dumps({"taken": int(time.time()), "accounts": []}))

    monkeypatch.setattr(b, "live_sql", ids)
    monkeypatch.setattr(b.subprocess, "run", lambda a, **_k: said.append(a))
    b.watch()
    assert [a[len(b.BERRY_ALERT)] for a in said] == [verb]
    assert (dest / "live-ids.json").exists()


def test_a_failed_id_list_keeps_the_last_one(dest: pathlib.Path, monkeypatch: pytest.MonkeyPatch) -> None:
    copy(dest, 0, "1")
    (dest / "live-ids.json").write_text('{"accounts": ["a"]}')

    def down(_work: pathlib.Path, _sql: str) -> None:
        raise subprocess.CalledProcessError(2, "docker")

    monkeypatch.setattr(b, "live_sql", down)
    monkeypatch.setattr(b.subprocess, "run", lambda *_a, **_k: None)
    b.watch()
    assert json.loads((dest / "live-ids.json").read_text()) == {"accounts": ["a"]}


def test_a_damaged_photo_is_not_sound() -> None:
    o = {"size": 3, "etag": '"' + hashlib.md5(b"abc").hexdigest() + '"'}  # noqa: S324
    assert [b.sound(o, d) for d in (b"abc", b"abd", b"ab")] == [True, False, False]


@pytest.mark.parametrize("bad", [{"id": "../../x", "version": "v"}, {"id": UID + "1", "version": "../v"}])
def test_a_file_name_can_not_leave_the_folder(bad: dict) -> None:
    with pytest.raises(SystemExit):
        b.photo_file(bad)
