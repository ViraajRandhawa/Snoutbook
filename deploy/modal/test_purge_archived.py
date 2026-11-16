"""The 30-day purge on an in-memory Firestore (ADR-0027). Run: pytest deploy/modal"""

from __future__ import annotations

import datetime as dt
import operator
from typing import Any

import pytest

from purge_archived import BATCH_SIZE, purge_archived

NOW = dt.datetime(2026, 12, 20, 3, 0, tzinfo=dt.timezone.utc)
DAY = dt.timedelta(days=1)

_OPS = {"==": operator.eq, "<=": operator.le, "<": operator.lt, ">=": operator.ge}


# --- a fake with the Admin SDK's shape --------------------------------------


class FakeDB:
    def __init__(self) -> None:
        self.docs: dict[str, dict[str, Any]] = {}
        self.commits: list[int] = []

    def collection(self, name: str) -> FakeCollection:
        return FakeCollection(self, name, None)

    def batch(self) -> FakeBatch:
        return FakeBatch(self)

    def put(self, path: str, **data: Any) -> None:
        self.docs[path] = data


class FakeDoc:
    def __init__(self, db: FakeDB, path: str) -> None:
        self.db, self.path = db, path
        self.id = path.rsplit("/", 1)[-1]

    @property
    def parent(self) -> FakeCollection:
        head, _, name = self.path.rsplit("/", 1)[0].rpartition("/")
        return FakeCollection(self.db, name, FakeDoc(self.db, head) if head else None)

    def collection(self, name: str) -> FakeCollection:
        return FakeCollection(self.db, name, self)

    def collections(self) -> list[FakeCollection]:
        prefix = self.path + "/"
        names = sorted({
            p[len(prefix):].split("/")[0] for p in self.db.docs if p.startswith(prefix)
        })
        return [FakeCollection(self.db, n, self) for n in names]

    def get(self) -> FakeSnap:
        return FakeSnap(self)


class FakeSnap:
    def __init__(self, ref: FakeDoc) -> None:
        self.reference, self.id = ref, ref.id
        self.exists = ref.path in ref.db.docs

    def to_dict(self) -> dict[str, Any] | None:
        data = self.reference.db.docs.get(self.reference.path)
        return dict(data) if data is not None else None


class FakeCollection:
    def __init__(self, db: FakeDB, name: str, parent: FakeDoc | None,
                 filters: tuple = (), limit: int | None = None) -> None:
        self.db, self.id, self.parent = db, name, parent
        self.filters, self._limit = filters, limit
        self.path = f"{parent.path}/{name}" if parent else name

    def document(self, doc_id: str) -> FakeDoc:
        return FakeDoc(self.db, f"{self.path}/{doc_id}")

    def where(self, *, filter: Any) -> FakeCollection:  # noqa: A002 (SDK name)
        return FakeCollection(self.db, self.id, self.parent,
                              self.filters + (filter,), self._limit)

    def limit(self, n: int) -> FakeCollection:
        return FakeCollection(self.db, self.id, self.parent, self.filters, n)

    def stream(self) -> list[FakeSnap]:
        out = []
        for path in sorted(self.db.docs):
            head, _, doc_id = path.rpartition("/")
            if head != self.path:
                continue
            data = self.db.docs[path]
            if all(
                f.field_path in data and _OPS[f.op_string](data[f.field_path], f.value)
                for f in self.filters
            ):
                out.append(FakeSnap(FakeDoc(self.db, path)))
        return out[: self._limit] if self._limit is not None else out


class FakeBatch:
    def __init__(self, db: FakeDB) -> None:
        self.db, self.ops = db, []

    def delete(self, ref: FakeDoc) -> None:
        self.ops.append(("delete", ref.path, None))

    def set(self, ref: FakeDoc, data: dict[str, Any]) -> None:
        self.ops.append(("set", ref.path, dict(data)))

    def commit(self) -> None:
        assert len(self.ops) <= 500, "Firestore refuses more than 500 writes"
        for kind, path, data in self.ops:
            if kind == "delete":
                self.db.docs.pop(path, None)
            else:
                self.db.docs[path] = data
        self.db.commits.append(len(self.ops))


# --- fixtures ----------------------------------------------------------------


def _dog(db: FakeDB, dog_id: str, *, days_ago: float, status: str = "archived",
         photos: int = 2, comments: int = 2, pin: bool = True) -> None:
    data: dict[str, Any] = {"name": "Moti", "status": status, "notes": "by the tea stall",
                            "photoBase64": "aGVybw=="}
    if days_ago is not None:
        data["archivedAt"] = NOW - days_ago * DAY
    db.put(f"dogs/{dog_id}", **data)
    for i in range(photos):
        db.put(f"dogs/{dog_id}/photos/p{i}", type="body", inlineData="eA==")
    db.put(f"dogs/{dog_id}/nose/n0", type="nose")
    for i in range(comments):
        db.put(f"dogs/{dog_id}/comments/c{i}", body="good boy", authorId="u1")
    if pin:
        db.put(f"mapPins/{dog_id}", cell="tdr1v9q", kind="street")


def _under(db: FakeDB, dog_id: str) -> list[str]:
    return sorted(p for p in db.docs if p.startswith(f"dogs/{dog_id}"))


def _quiet(_: str) -> None:
    pass


# --- tests -------------------------------------------------------------------


def test_deletes_a_dog_archived_30_days_ago_with_everything_under_it():
    db = FakeDB()
    _dog(db, "old", days_ago=30)
    run = purge_archived(db, now=NOW, dry_run=False, log=_quiet)
    assert _under(db, "old") == []
    assert "mapPins/old" not in db.docs
    [dog] = run.dogs
    assert dog.finished
    assert dict(dog.deleted) == {"photos": 2, "nose": 1, "comments": 2,
                                 "mapPins": 1, "dogs": 1}


def test_leaves_younger_archived_dogs_active_dogs_and_legacy_archives_alone():
    db = FakeDB()
    _dog(db, "young", days_ago=29.9)
    _dog(db, "active", days_ago=40, status="active")
    _dog(db, "legacy", days_ago=None)  # archived before archivedAt existed
    db.docs["dogs/legacy"].pop("archivedAt", None)
    before = dict(db.docs)
    run = purge_archived(db, now=NOW, dry_run=False, log=_quiet)
    assert db.docs == before
    assert run.dogs == []


def test_dry_run_writes_nothing_and_reports_what_it_would_do():
    db = FakeDB()
    _dog(db, "old", days_ago=45)
    before = dict(db.docs)
    lines: list[str] = []
    run = purge_archived(db, now=NOW, dry_run=True, log=lines.append)
    assert db.docs == before
    assert db.commits == []
    assert run.dogs[0].deleted["photos"] == 2
    assert any("would delete" in line for line in lines)
    assert "DRY RUN" in lines[-1]


def test_a_comment_with_an_open_report_is_kept_and_the_dog_becomes_a_tombstone():
    db = FakeDB()
    _dog(db, "old", days_ago=31)
    db.put("reports/r1", targetType="comment", dogId="old", commentId="c1",
           bodySnapshot="x", reason="spam")
    db.put("reports/r2", targetType="comment", dogId="old", commentId="c0",
           bodySnapshot="x", reason="spam", handledAt=NOW - DAY)
    run = purge_archived(db, now=NOW, dry_run=False, log=_quiet)
    assert _under(db, "old") == ["dogs/old", "dogs/old/comments/c1"]
    # The tombstone names nothing and shows nothing, but is still found.
    assert db.docs["dogs/old"] == {"status": "archived",
                                   "archivedAt": NOW - 31 * DAY,
                                   "purgeHeldAt": NOW}
    assert "mapPins/old" not in db.docs
    assert run.dogs[0].held_comments == ["c1"]
    # Reports are never touched.
    assert "reports/r1" in db.docs and "reports/r2" in db.docs

    # Once the report is handled, the next run finishes the dog.
    db.docs["reports/r1"]["handledAt"] = NOW
    later = purge_archived(db, now=NOW + DAY, dry_run=False, log=_quiet)
    assert _under(db, "old") == []
    assert later.dogs[0].finished


def test_an_open_report_on_the_dog_itself_holds_everything():
    db = FakeDB()
    _dog(db, "old", days_ago=60)
    db.put("reports/r1", targetType="dog", dogId="old", bodySnapshot="x",
           reason="personal-info")
    before = dict(db.docs)
    run = purge_archived(db, now=NOW, dry_run=False, log=_quiet)
    assert db.docs == before
    assert run.dogs[0].held_by_dog_report


def test_a_report_on_a_comment_already_gone_holds_nothing():
    db = FakeDB()
    _dog(db, "old", days_ago=31, comments=1)
    db.put("reports/r1", targetType="comment", dogId="old", commentId="gone",
           bodySnapshot="x", reason="spam")
    purge_archived(db, now=NOW, dry_run=False, log=_quiet)
    assert _under(db, "old") == []


def test_other_dogs_and_their_reports_are_untouched():
    db = FakeDB()
    _dog(db, "old", days_ago=31)
    _dog(db, "neighbour", days_ago=2)
    db.put("reports/r9", targetType="comment", dogId="neighbour", commentId="c0",
           bodySnapshot="x", reason="spam")
    purge_archived(db, now=NOW, dry_run=False, log=_quiet)
    assert len(_under(db, "neighbour")) == 1 + 2 + 1 + 2
    assert "mapPins/neighbour" in db.docs


def test_big_dogs_are_deleted_in_batches_under_firestores_limit():
    db = FakeDB()
    _dog(db, "big", days_ago=31, comments=900)
    purge_archived(db, now=NOW, dry_run=False, log=_quiet)
    assert _under(db, "big") == []
    assert len(db.commits) == 3
    assert max(db.commits) <= BATCH_SIZE


def test_a_run_is_capped_and_says_more_remain():
    db = FakeDB()
    for i in range(5):
        _dog(db, f"d{i}", days_ago=40, photos=0, comments=0, pin=False)
    lines: list[str] = []
    run = purge_archived(db, now=NOW, dry_run=False, max_dogs=3, log=lines.append)
    assert len(run.dogs) == 3 and run.more_remain
    assert "more remain" in lines[-1]
    purge_archived(db, now=NOW, dry_run=False, max_dogs=3, log=_quiet)
    assert not any(p.startswith("dogs/") for p in db.docs)


def test_logs_carry_ids_and_counts_never_names_or_notes():
    db = FakeDB()
    _dog(db, "old", days_ago=31)
    lines: list[str] = []
    purge_archived(db, now=NOW, dry_run=False, log=lines.append)
    text = "\n".join(lines)
    assert "old" in text
    for secret in ("Moti", "tea stall", "good boy", "aGVybw=="):
        assert secret not in text


@pytest.mark.parametrize("days", [0, 15, 29])
def test_never_before_30_days(days: int):
    db = FakeDB()
    _dog(db, "d", days_ago=days)
    purge_archived(db, now=NOW, dry_run=False, log=_quiet)
    assert "dogs/d" in db.docs
