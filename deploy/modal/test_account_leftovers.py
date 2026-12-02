"""What a deleted account leaves behind (ADR-0043), on the in-memory Firestore."""

from __future__ import annotations

import copy
import pathlib
import re
from typing import Any

import pytest
from account_leftovers import (
    DELETE_FIELD,
    MAX_REPORTS,
    REPORT_DAYS,
    FailedPrecondition,
    NotFound,
    account_leftovers,
)
from dog_purge import open_reports
from test_purge_deleted import DAY, NOW, FakeDB, FakeDoc, FakeSnap


class Denied(Exception):
    """PERMISSION_DENIED, as the SDK raises it from a write."""


class DB(FakeDB):
    """The fake with single-document updates, preconditions and write faults."""

    def __init__(self) -> None:
        super().__init__()
        self.writes: list[str] = []
        self.deny_after: int | None = None
        self.before_write: Any = None

    def write_option(self, *, last_update_time: Any) -> Any:
        return last_update_time


def _update(self: FakeDoc, data: dict[str, Any], option: Any = None) -> None:
    db: Any = self.db
    if db.before_write:
        hook, db.before_write = db.before_write, None
        hook()
    if db.deny_after is not None and len(db.writes) >= db.deny_after:
        raise Denied(self.path)
    if self.path not in db.docs:
        raise NotFound(self.path)
    if option is not None and option != db.docs[self.path]:
        raise FailedPrecondition(self.path)
    doc = {**db.docs[self.path], **data}
    db.docs[self.path] = {k: v for k, v in doc.items() if v is not DELETE_FIELD}
    db.writes.append(self.path)


@pytest.fixture(autouse=True)
def sdk(monkeypatch: pytest.MonkeyPatch) -> None:
    init = FakeSnap.__init__

    def with_time(self: FakeSnap, *args: Any, **kwargs: Any) -> None:
        init(self, *args, **kwargs)
        self.update_time = copy.deepcopy(self.reference.db.docs.get(self.reference.path))

    monkeypatch.setattr(FakeSnap, "__init__", with_time)
    monkeypatch.setattr(FakeDoc, "update", _update, raising=False)


def _db() -> DB:
    db = DB()
    for uid in ("u-here", "u-other"):
        db.put(f"users/{uid}", displayName="x")
    return db


def _dog(db: DB, dog_id: str, owner: str = "", photos: int = 2, **extra: Any) -> None:
    db.put(f"dogs/{dog_id}", registeredBy=owner, **{"status": "active", **extra})
    for i in range(photos):
        db.put(f"dogs/{dog_id}/photos/p{i}", uploadedBy=owner or "u-gone", inlineData="eA==")


def _report(db: DB, rid: str, *, age: int = 10, handled: int | None = None,
            reporter: str = "u-here", author: str | None = "u-gone") -> None:
    doc: dict[str, Any] = dict(
        targetType="comment", dogId="d", commentId="c", reason="spam",
        reporterId=reporter, bodySnapshot="words", createdAt=NOW - age * DAY)
    if author is not None:
        doc["authorId"] = author
    if handled is not None:
        doc["handledAt"] = NOW - handled * DAY
    db.put(f"reports/{rid}", **doc)


def _run(db: DB, **kw: Any):
    return account_leftovers(db, now=NOW, **{"dry_run": False, "log": lambda _: None, **kw})


def _uids(db: DB, dog_id: str) -> list[str]:
    return [d["uploadedBy"] for p, d in sorted(db.docs.items())
            if p.startswith(f"dogs/{dog_id}/photos/")]


# --- photos ------------------------------------------------------------------


def test_a_deattributed_dogs_photos_lose_the_uid_and_nothing_else():
    db = _db()
    _dog(db, "left")
    _dog(db, "owned", owner="u-here")
    run = _run(db)
    assert (run.dogs, run.photos_cleared) == (1, 2)
    assert _uids(db, "left") == ["", ""] and _uids(db, "owned") == ["u-here"] * 2
    assert db.docs["dogs/left/photos/p0"]["inlineData"] == "eA=="
    assert db.docs["dogs/left"] == {"registeredBy": "", "status": "active", "photosUnlinked": True}
    assert "photosUnlinked" not in db.docs["dogs/owned"]
    assert _run(db).dogs == 0  # marked: not read again


def test_a_dog_held_by_an_open_report_keeps_its_photos_as_they_are():
    db = _db()
    _dog(db, "held", status="deleted", deletedBy="u-gone")
    del db.docs["dogs/held"]["registeredBy"]
    _dog(db, "held2", status="deleted")
    assert _run(db).photos_cleared == 0
    assert _uids(db, "held") == _uids(db, "held2") == ["u-gone"] * 2


def test_photos_cap_then_the_next_run_goes_on():
    db = _db()
    _dog(db, "a", photos=3)
    _dog(db, "b", photos=1)
    run = _run(db, max_photos=2)
    assert run.photos_cleared == 2 and run.more_remain
    assert "photosUnlinked" not in db.docs["dogs/a"]
    run = _run(db, max_photos=2)
    assert run.photos_cleared == 2 and not run.more_remain
    assert _uids(db, "a") + _uids(db, "b") == [""] * 4


# --- reports -----------------------------------------------------------------


def test_an_open_report_keeps_its_ids_when_the_account_is_gone():
    db = _db()
    _report(db, "r", reporter="u-gone2")
    before = copy.deepcopy(db.docs)
    _run(db)
    assert db.docs == before
    assert open_reports(db, "d")  # and still holds the dog


@pytest.mark.parametrize(("reporter", "author", "expect"), [
    ("u-here", "u-gone", {"reporterId": "u-here", "authorId": None, "bodySnapshot": ""}),
    ("u-gone", "u-here", {"reporterId": "", "authorId": "u-here", "bodySnapshot": "words"}),
    ("u-gone", "u-gone2", {"reporterId": "", "authorId": None, "bodySnapshot": ""}),
    ("u-here", "u-other", {"reporterId": "u-here", "authorId": "u-other", "bodySnapshot": "words"}),
    ("u-here", None, {"reporterId": "u-here", "authorId": None, "bodySnapshot": "words"}),
])
def test_a_settled_report_loses_only_what_belongs_to_the_gone(reporter, author, expect):
    db = _db()
    _report(db, "r", handled=2, reporter=reporter, author=author)
    _run(db)
    assert {k: db.docs["reports/r"].get(k) for k in expect} == expect
    assert db.docs["reports/r"]["handledAt"] == NOW - 2 * DAY
    assert _run(db).reports_cleared == 0


def test_a_report_settled_less_than_a_day_ago_waits():
    db = _db()
    _report(db, "r", handled=0)
    assert _run(db).reports_cleared == 0
    assert db.docs["reports/r"]["authorId"] == "u-gone"


def test_reports_go_at_the_policys_limit_open_or_settled():
    db = _db()
    _report(db, "old-open", age=REPORT_DAYS)
    _report(db, "old-settled", age=REPORT_DAYS + 1, handled=300)
    _report(db, "young", age=REPORT_DAYS - 1)
    run = _run(db)
    assert (run.reports_deleted, run.open_deleted, run.reports_cleared) == (2, 1, 0)
    assert [p for p in db.docs if p.startswith("reports/")] == ["reports/young"]
    assert REPORT_DAYS <= 364


def test_reports_are_deleted_in_one_capped_batch():
    db = _db()
    for i in range(MAX_REPORTS + 3):
        _report(db, f"r{i:04}", age=400)
    run = _run(db)
    assert run.reports_deleted == MAX_REPORTS and run.more_remain
    assert db.commits == [MAX_REPORTS]
    run = _run(db)
    assert run.reports_deleted == 3 and not run.more_remain


# --- dry run and faults ------------------------------------------------------


def _mess() -> DB:
    db = _db()
    _dog(db, "a")
    _dog(db, "b")
    _report(db, "old", age=400)
    _report(db, "s1", handled=2)
    _report(db, "s2", handled=3, reporter="u-gone")
    return db


def test_a_dry_run_is_the_default_counts_the_same_and_writes_nothing():
    db = _mess()
    before, lines = copy.deepcopy(db.docs), []
    dry = account_leftovers(db, now=NOW, log=lines.append)
    assert db.docs == before and db.writes == [] and db.commits == []
    assert "DRY RUN" in lines[0]
    live = _run(db)
    for name in ("dogs", "photos_cleared", "reports_deleted", "open_deleted", "reports_cleared"):
        assert getattr(dry, name) == getattr(live, name) > 0 or name == "open_deleted"


@pytest.mark.parametrize("allowed", range(8))
def test_permission_denied_midway_then_a_retry_ends_the_same(allowed: int):
    whole = _mess()
    _run(whole)
    assert len(whole.writes) == 8
    db, lines = _mess(), []
    db.deny_after = allowed
    with pytest.raises(Denied):
        _run(db, log=lines.append)
    assert len(db.writes) == allowed and len(lines) == 1
    # A dog is never marked before all its photos are done.
    for dog in ("a", "b"):
        assert "photosUnlinked" not in db.docs[f"dogs/{dog}"] or _uids(db, dog) == ["", ""]
    db.deny_after = None
    _run(db)
    assert db.docs == whole.docs


def test_two_runs_at_once_end_the_same():
    whole = _mess()
    _run(whole)
    db = _mess()
    db.before_write = lambda: _run(db)  # a whole second run inside the first
    run = _run(db)
    assert db.docs == whole.docs and run.skipped == 1


def test_a_report_reopened_after_it_was_read_keeps_its_ids():
    db = _db()
    _report(db, "r", handled=2)
    db.before_write = lambda: db.docs.update(
        {"reports/r": {k: v for k, v in db.docs["reports/r"].items() if k != "handledAt"}})
    run = _run(db)
    assert (run.reports_cleared, run.skipped) == (0, 1)
    assert db.docs["reports/r"]["authorId"] == "u-gone"


def test_a_photo_deleted_meanwhile_does_not_stop_the_run():
    db = _db()
    _dog(db, "a")
    db.before_write = lambda: db.docs.pop("dogs/a/photos/p0")
    run = _run(db)
    assert (run.photos_cleared, run.skipped) == (1, 1)
    assert db.docs["dogs/a"]["photosUnlinked"] is True


def test_the_log_has_counts_only():
    lines: list[str] = []
    _run(_mess(), log=lines.append)
    assert len(lines) == 1 and not re.search(r"u-|words|s1", lines[0])


def test_the_upkeep_app_carries_it_and_is_live_after_its_dry_run():
    source = (pathlib.Path(__file__).resolve().parent / "snoutbook_upkeep.py").read_text()
    assert '"/root/account_leftovers.py"' in source
    assert "ACCOUNT_LEFTOVERS_LIVE = True" in source
    assert "(account_leftovers, not ACCOUNT_LEFTOVERS_LIVE)" in source


# --- push tokens (ADR-0044) ---------------------------------------------------


def _tokens(db: DB, uid: str, age: float) -> None:
    db.put(f"pushTokens/{uid}", tokens={"t": {"platform": "ios"}}, dogScanned=True,
           updatedAt=NOW - age * DAY)


def test_a_gone_accounts_push_tokens_go_after_a_day():
    db = _db()
    _tokens(db, "u-here", 5)  # still has an account
    _tokens(db, "u-gone", 5)
    _tokens(db, "u-new", 0.5)  # no users doc yet: a new account, perhaps
    dry = account_leftovers(db, now=NOW, log=lambda _: None)
    assert dry.push_tokens_deleted == 1 and "pushTokens/u-gone" in db.docs
    run = _run(db)
    assert run.push_tokens_deleted == 1
    assert sorted(p for p in db.docs if p.startswith("pushTokens/")) == [
        "pushTokens/u-here", "pushTokens/u-new"]
    assert _run(db).push_tokens_deleted == 0
