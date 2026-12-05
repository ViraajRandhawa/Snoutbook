"""Draft photos left behind (ADR-0045), on the in-memory Firestore."""

from __future__ import annotations

import pathlib
import re
from typing import Any

from draft_photos import DRAFT_HOURS, MAX_DRAFTS, draft_photos
from test_purge_deleted import DAY, NOW, FakeCollection, FakeDB, FakeSnap

HOUR = DAY / 24


class Group(FakeCollection):
    """A collection-group query: every collection called ``name``, anywhere."""

    def stream(self) -> list[FakeSnap]:
        out = []
        for path in sorted(self.db.docs):
            head, _, _ = path.rpartition("/")
            if head.rpartition("/")[2] != self.id:
                continue
            here = FakeCollection(self.db, self.id, None, self.filters, None, self._fields)
            here.path = head
            out += [s for s in here.stream() if s.reference.path == path]
        return out[: self._limit] if self._limit is not None else out

    def where(self, *, filter: Any) -> Group:  # noqa: A002 (SDK name)
        return Group(self.db, self.id, None, self.filters + (filter,), self._limit,
                     self._fields)

    def limit(self, n: int) -> Group:
        return Group(self.db, self.id, None, self.filters, n, self._fields)

    def select(self, field_paths: list[str]) -> Group:
        return Group(self.db, self.id, None, self.filters, self._limit, tuple(field_paths))


class DB(FakeDB):
    def collection_group(self, name: str) -> Group:
        return Group(self, name, None)


def _draft(db: DB, path: str, age: Any) -> None:
    db.put(path, type="body", uploadedBy="u1", inlineData="aGk=", draft=True,
           createdAt=NOW - age)


def _quiet(_: str) -> None:
    pass


def test_old_drafts_go_young_ones_stay():
    db = DB()
    _draft(db, "dogs/never/photos/a", DAY + HOUR)  # app killed mid-wizard
    _draft(db, "dogs/open/photos/b", HOUR)  # a wizard still open
    run = draft_photos(db, now=NOW, dry_run=False, log=_quiet)
    assert "dogs/never/photos/a" not in db.docs
    assert "dogs/open/photos/b" in db.docs
    assert (run.deleted, run.young, run.more_remain) == (1, 1, False)


def test_a_leftover_draft_under_a_registered_dog_goes_its_photos_stay():
    db = DB()
    db.put("dogs/fofo", name="Fofo", status="active", registeredBy="u1")
    db.put("dogs/fofo/photos/kept", type="body", uploadedBy="u1", inlineData="aGk=",
           createdAt=NOW - 3 * DAY)  # published: no draft mark
    _draft(db, "dogs/fofo/photos/removed", 2 * DAY)
    draft_photos(db, now=NOW, dry_run=False, log=_quiet)
    assert "dogs/fofo" in db.docs
    assert "dogs/fofo/photos/kept" in db.docs
    assert "dogs/fofo/photos/removed" not in db.docs


def test_only_draft_true_counts_whatever_else_it_holds():
    db = DB()
    db.put("dogs/x/photos/f", type="body", draft=False, createdAt=NOW - 9 * DAY)
    db.put("dogs/x/photos/s", type="body", draft="true", createdAt=NOW - 9 * DAY)
    db.put("dogs/x/comments/c", draft=True, createdAt=NOW - 9 * DAY)
    run = draft_photos(db, now=NOW, dry_run=False, log=_quiet)
    assert run.deleted == 0
    assert len(db.docs) == 3


def test_the_cutoff_is_a_day():
    db = DB()
    _draft(db, "dogs/a/photos/just-over", DRAFT_HOURS * HOUR + HOUR / 60)
    _draft(db, "dogs/a/photos/just-under", DRAFT_HOURS * HOUR - HOUR / 60)
    draft_photos(db, now=NOW, dry_run=False, log=_quiet)
    assert "dogs/a/photos/just-over" not in db.docs
    assert "dogs/a/photos/just-under" in db.docs


def test_a_draft_without_a_date_is_no_wizards_and_goes():
    db = DB()
    db.put("dogs/a/photos/p", type="body", draft=True)
    assert draft_photos(db, now=NOW, dry_run=False, log=_quiet).deleted == 1
    assert not db.docs


def test_dry_run_writes_nothing_and_says_what_it_would_do():
    db = DB()
    _draft(db, "dogs/a/photos/p", 2 * DAY)
    lines: list[str] = []
    run = draft_photos(db, now=NOW, dry_run=True, log=lines.append)
    assert run.deleted == 1
    assert "dogs/a/photos/p" in db.docs
    assert db.commits == []
    assert lines and "DRY RUN" in lines[0] and "would delete 1" in lines[0]


def test_a_run_is_capped_in_one_batch_and_says_more_remain():
    db = DB()
    for i in range(MAX_DRAFTS + 5):
        _draft(db, f"dogs/d{i:04}/photos/p", 2 * DAY)
    run = draft_photos(db, now=NOW, dry_run=False, log=_quiet)
    assert run.deleted == MAX_DRAFTS and run.more_remain
    assert db.commits == [MAX_DRAFTS]
    assert len(db.docs) == 5
    assert draft_photos(db, now=NOW, dry_run=False, log=_quiet).deleted == 5


def test_logs_carry_counts_never_ids():
    db = DB()
    _draft(db, "dogs/SecretDogId/photos/SecretPhotoId", 2 * DAY)
    lines: list[str] = []
    draft_photos(db, now=NOW, dry_run=False, log=lines.append)
    assert not any("Secret" in line for line in lines)


def test_the_upkeep_app_runs_it_and_ships_the_file():
    src = (pathlib.Path(__file__).parent / "snoutbook_upkeep.py").read_text()
    assert 'add_local_file(str(HERE / "draft_photos.py")' in src
    assert re.search(r"\(draft_photos, not DRAFT_PHOTOS_LIVE\)", src)
