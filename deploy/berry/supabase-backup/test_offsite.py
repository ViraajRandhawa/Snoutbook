"""The Drive copy, with real age and rclone and a local folder in place of Drive."""

from __future__ import annotations

import datetime
import json
import pathlib
import shutil
import subprocess

import pytest
import supabase_backup as b
from test_supabase_backup import copy

pytestmark = pytest.mark.skipif(not (shutil.which("age") and shutil.which("rclone")), reason="needs age and rclone")


class World:
    def __init__(self, tmp: pathlib.Path) -> None:
        self.dest, self.drive, self.key = tmp / "dest", tmp / "drive/snoutbook", tmp / "key"
        for d in ("db", "photos", "ids"):
            (self.dest / d).mkdir(parents=True)
        (self.dest / "ids/20261225T000000Z.json").write_text("{}")
        out = subprocess.run(["age-keygen", "-o", str(self.key)], check=True, capture_output=True, text=True)
        (tmp / "recipient").write_text(out.stderr.split()[-1] + "\n")

    def names(self) -> list[str]:
        return sorted(f.name for f in self.drive.iterdir())

    def put(self, name: str) -> None:
        self.drive.mkdir(parents=True, exist_ok=True)
        (self.drive / name).write_bytes(b"old")


@pytest.fixture
def w(tmp_path: pathlib.Path, monkeypatch: pytest.MonkeyPatch) -> World:
    w = World(tmp_path)
    monkeypatch.setattr(b, "DEST", w.dest)
    monkeypatch.setattr(b, "DRIVE", str(w.drive))
    monkeypatch.setattr(b, "RECIPIENT", tmp_path / "recipient")
    monkeypatch.setattr(b, "RCLONE", ["rclone", "--config", "/dev/null"])
    return w


def day(ago: int) -> str:
    return (datetime.datetime.now(datetime.UTC) - datetime.timedelta(days=ago)).strftime("%Y-%m-%d")


def test_what_comes_back_is_what_went(w: World, tmp_path: pathlib.Path) -> None:
    c = copy(w.dest, 0, "12")
    (c / "db.dump").write_bytes(b"d" * 3_000_000)
    assert b.offsite() == 0
    assert w.names() == [day(0)]
    locked = (w.drive / day(0)).read_bytes()
    assert locked.startswith(b"age-encryption.org")
    assert b"dddddddd" not in locked
    out = tmp_path / "out"
    out.mkdir()
    tar = subprocess.run(["age", "-d", "-i", str(w.key), str(w.drive / day(0))], check=True, capture_output=True).stdout
    subprocess.run(["tar", "-x", "-C", str(out)], input=tar, check=True)
    for d in ("db", "photos", "ids"):
        subprocess.run(["diff", "-r", str(w.dest / d), str(out / d)], check=True)


def test_a_second_run_sends_nothing_again(w: World, monkeypatch: pytest.MonkeyPatch) -> None:
    copy(w.dest, 0, "1")
    b.offsite()
    monkeypatch.setattr(b, "send", lambda *_a: pytest.fail("sent twice"))
    assert b.offsite() == 0


def test_old_ones_go_and_other_files_stay(w: World) -> None:
    copy(w.dest, 0, "1")
    for name in (day(14), day(13), "notes.txt"):
        w.put(name)
    b.offsite()
    assert w.names() == sorted([day(13), day(0), "notes.txt"])


def test_no_new_one_arrives(w: World, monkeypatch: pytest.MonkeyPatch) -> None:
    """Expired ones go all the same, the newest stays, and the bad upload is no copy."""
    copy(w.dest, 0, "1")
    for name in (day(30), day(20)):
        w.put(name)
    real = b.send
    monkeypatch.setattr(b, "send", lambda c: real(c)[:-1] + "x")
    assert b.offsite() == 1
    assert w.names() == [day(20)]
    assert not (w.dest / "offsite.json").exists()


def test_a_stopped_upload_is_never_a_copy(w: World, monkeypatch: pytest.MonkeyPatch) -> None:
    copy(w.dest, 0, "1")
    monkeypatch.setattr(b.tarfile.TarFile, "add", lambda *_a: (_ for _ in ()).throw(OSError("gone")))
    assert b.offsite() == 1
    assert day(0) not in (w.names() if w.drive.exists() else [])
    w.put(b.PART)
    monkeypatch.undo()
    monkeypatch.setattr(b, "DEST", w.dest)
    monkeypatch.setattr(b, "DRIVE", str(w.drive))
    monkeypatch.setattr(b, "RECIPIENT", w.key.parent / "recipient")
    monkeypatch.setattr(b, "RCLONE", ["rclone", "--config", "/dev/null"])
    assert b.offsite() == 0
    assert w.names() == [day(0)]


def test_a_newer_copy_of_the_same_day_replaces_the_first(w: World, monkeypatch: pytest.MonkeyPatch) -> None:
    c = copy(w.dest, 0, "1")
    b.offsite()
    first = (w.drive / day(0)).read_bytes()
    newer = c.with_name(c.name[:9] + "235959Z")
    c.rename(newer)
    assert b.offsite() == 0
    assert (w.names(), b.sent_last()["copy"]) == ([day(0)], newer.name)
    assert (w.drive / day(0)).read_bytes() != first


@pytest.mark.parametrize("text", ["", "[]", "{"])
def test_a_lost_note_only_means_sending_again(w: World, text: str) -> None:
    copy(w.dest, 0, "1")
    (w.dest / "offsite.json").write_text(text)
    assert b.offsite() == 0
    assert b.sent_last()["date"] == day(0)


@pytest.mark.parametrize(("folder", "name"), [("gdrive:", "2026-12-01"), ("gdrive:streamvault", "2026-12-01"),
                                              ("gdrive:berry-backups/snoutbook", "../restic-mc")])
def test_deletes_only_our_own(monkeypatch: pytest.MonkeyPatch, folder: str, name: str) -> None:
    monkeypatch.setattr(b, "DRIVE", folder)
    monkeypatch.setattr(b.subprocess, "run", lambda *_a, **_k: pytest.fail("deleted"))
    with pytest.raises(SystemExit):
        b.drop_from_drive(name)


@pytest.mark.parametrize(("days", "verb"), [(1.4, "clear"), (1.6, "raise"), (None, "raise")])
def test_alert_for_the_drive_copy(w: World, monkeypatch: pytest.MonkeyPatch, days: float | None, verb: str) -> None:
    copy(w.dest, 0, "1")
    if days:
        at = datetime.datetime.now(datetime.UTC) - datetime.timedelta(days=days)
        (w.dest / "offsite.json").write_text(json.dumps({"copy": at.strftime("%Y%m%dT%H%M%SZ")}))
    said: list[list[str]] = []
    monkeypatch.setattr(b, "live_sql", lambda box, *_a: (box / "next.part").write_text("{}"))
    monkeypatch.setattr(b.subprocess, "run", lambda a, **_k: said.append(a))
    b.watch()
    assert [a[len(b.BERRY_ALERT)] for a in said] == [verb]
    assert verb == "clear" or "copy on Drive" in said[0][-1]


def test_without_a_key_nothing_leaves(w: World, monkeypatch: pytest.MonkeyPatch, tmp_path: pathlib.Path) -> None:
    copy(w.dest, 0, "1")
    monkeypatch.setattr(b, "RECIPIENT", tmp_path / "none")
    assert b.offsite() == 0
    assert not w.drive.exists()
