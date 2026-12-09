"""Delete for good, and the daily job that finishes held deletes, on an in-memory
Firestore (ADR-0030). Run: pytest deploy/modal"""

from __future__ import annotations

import datetime as dt
import operator
from types import SimpleNamespace
from typing import Any

import pytest

from dog_purge import erase_dog
from purge_deleted import BATCH_SIZE, purge_deleted

NOW = dt.datetime(2026, 12, 20, 3, 0, tzinfo=dt.timezone.utc)
DAY = dt.timedelta(days=1)

def _has(data: dict[str, Any], path: str) -> bool:
    head, _, rest = path.partition(".")
    if not rest:
        return head in data
    return isinstance(data.get(head), dict) and _has(data[head], rest)


def _at(data: dict[str, Any], path: str) -> Any:
    head, _, rest = path.partition(".")
    return _at(data[head], rest) if rest else data[head]


_OPS = {"==": operator.eq, "<=": operator.le, "<": operator.lt, ">=": operator.ge, ">": operator.gt}


# --- a fake with the Admin SDK's shape --------------------------------------


class AlreadyExists(Exception):
    pass


class FakeDB:
    def __init__(self) -> None:
        self.docs: dict[str, dict[str, Any]] = {}
        self.commits: list[int] = []

    def collection(self, name: str) -> FakeCollection:
        return FakeCollection(self, name, None)

    def batch(self) -> FakeBatch:
        return FakeBatch(self)

    def run_transaction(self, work: Any) -> Any:
        """Like ``firestore.transactional``: [work] reads through the transaction,
        then writes; it all lands at once at the end."""
        tx = FakeTransaction(self)
        out = work(tx)
        tx.commit()
        return out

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

    def get(self, transaction: FakeTransaction | None = None) -> FakeSnap:
        if transaction is not None:
            assert not transaction.ops, "a transaction refuses a read after a write"
        return FakeSnap(self)


class FakeSnap:
    def __init__(self, ref: FakeDoc, fields: tuple[str, ...] | None = None) -> None:
        self.reference, self.id = ref, ref.id
        self.exists = ref.path in ref.db.docs
        self._fields = fields

    def to_dict(self) -> dict[str, Any] | None:
        data = self.reference.db.docs.get(self.reference.path)
        if data is None:
            return None
        if self._fields is not None:  # a projection, like the SDK's select()
            tops = {f.split(".")[0] for f in self._fields}  # 'a.b' keeps a
            return {k: v for k, v in data.items() if k in tops}
        return dict(data)


class FakeCollection:
    def __init__(self, db: FakeDB, name: str, parent: FakeDoc | None,
                 filters: tuple = (), limit: int | None = None,
                 fields: tuple[str, ...] | None = None) -> None:
        self.db, self.id, self.parent = db, name, parent
        self.filters, self._limit, self._fields = filters, limit, fields
        self.path = f"{parent.path}/{name}" if parent else name

    def document(self, doc_id: str) -> FakeDoc:
        return FakeDoc(self.db, f"{self.path}/{doc_id}")

    def where(self, *, filter: Any) -> FakeCollection:  # noqa: A002 (SDK name)
        return FakeCollection(self.db, self.id, self.parent,
                              self.filters + (filter,), self._limit, self._fields)

    def limit(self, n: int) -> FakeCollection:
        return FakeCollection(self.db, self.id, self.parent, self.filters, n, self._fields)

    def select(self, field_paths: list[str]) -> FakeCollection:
        return FakeCollection(self.db, self.id, self.parent, self.filters, self._limit,
                              tuple(field_paths))

    def count(self) -> Any:
        """The SDK's aggregation: ``count().get()[0][0].value``."""
        result = SimpleNamespace(value=len(self.stream()))
        return SimpleNamespace(get=lambda: [[result]])

    def stream(self) -> list[FakeSnap]:
        out = []
        for path in sorted(self.db.docs):
            head, _, doc_id = path.rpartition("/")
            if head != self.path:
                continue
            data = self.db.docs[path]
            if all(
                _has(data, f.field_path) and _OPS[f.op_string](_at(data, f.field_path), f.value)
                for f in self.filters
            ):
                out.append(FakeSnap(FakeDoc(self.db, path), self._fields))
        return out[: self._limit] if self._limit is not None else out


class FakeBatch:
    def __init__(self, db: FakeDB) -> None:
        self.db, self.ops = db, []

    def delete(self, ref: FakeDoc) -> None:
        self.ops.append(("delete", ref.path, None))

    def set(self, ref: FakeDoc, data: dict[str, Any]) -> None:
        self.ops.append(("set", ref.path, dict(data)))

    def update(self, ref: FakeDoc, data: dict[str, Any]) -> None:
        self.ops.append(("update", ref.path, dict(data)))

    def create(self, ref: FakeDoc, data: dict[str, Any]) -> None:
        self.ops.append(("create", ref.path, dict(data)))

    def commit(self) -> None:
        assert len(self.ops) <= 500, "Firestore refuses more than 500 writes"
        # All or nothing, like Firestore: a create of an existing doc fails the batch.
        for kind, path, _ in self.ops:
            if kind == "create" and path in self.db.docs:
                raise AlreadyExists(path)
        for kind, path, data in self.ops:
            if kind == "delete":
                self.db.docs.pop(path, None)
            elif kind == "update":
                assert path in self.db.docs, "update needs an existing doc"
                doc = dict(self.db.docs[path])
                for key, value in data.items():
                    top, _, rest = key.partition(".")
                    assert "." not in rest
                    doc[top] = {**doc[top], rest: value} if rest else value
                self.db.docs[path] = doc
            else:
                self.db.docs[path] = data
        self.db.commits.append(len(self.ops))


class FakeTransaction(FakeBatch):
    """A batch that reads also go through (``ref.get(transaction=tx)``)."""


# --- fixtures ----------------------------------------------------------------


def _dog(db: FakeDB, dog_id: str, *, status: str = "active", photos: int = 2,
         comments: int = 2, pin: bool = True, **extra: Any) -> None:
    db.put(f"dogs/{dog_id}", name="Moti", status=status, notes="by the tea stall",
           registeredBy="u-owner", photoBase64="aGVybw==", **extra)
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


# --- erase_dog: what "Delete for good" does at once --------------------------


@pytest.mark.parametrize("status", ["active", "archived"])
def test_erase_deletes_the_dog_and_everything_under_it(status: str):
    db = FakeDB()
    _dog(db, "d", status=status)
    outcome = erase_dog(db, "d", now=NOW)
    assert _under(db, "d") == []
    assert "mapPins/d" not in db.docs
    assert outcome.finished
    assert dict(outcome.deleted) == {"photos": 2, "nose": 1, "comments": 2,
                                     "mapPins": 1, "dogs": 1}


def test_erase_leaves_other_dogs_and_their_pins_alone():
    db = FakeDB()
    _dog(db, "d")
    _dog(db, "neighbour")
    erase_dog(db, "d", now=NOW)
    assert len(_under(db, "neighbour")) == 1 + 2 + 1 + 2
    assert "mapPins/neighbour" in db.docs


def test_erase_is_idempotent_and_clears_orphans():
    db = FakeDB()
    _dog(db, "d")
    del db.docs["dogs/d"]  # an earlier run died after the subtree started
    outcome = erase_dog(db, "d", now=NOW)
    assert _under(db, "d") == [] and "mapPins/d" not in db.docs
    assert "dogs" not in outcome.deleted
    assert erase_dog(db, "d", now=NOW).finished


def test_a_comment_with_an_open_report_is_kept_and_the_dog_becomes_a_tombstone():
    db = FakeDB()
    _dog(db, "d")
    db.put("reports/r1", targetType="comment", dogId="d", commentId="c1",
           bodySnapshot="x", reason="spam")
    db.put("reports/r2", targetType="comment", dogId="d", commentId="c0",
           bodySnapshot="x", reason="spam", handledAt=NOW - DAY)
    outcome = erase_dog(db, "d", now=NOW)
    assert _under(db, "d") == ["dogs/d", "dogs/d/comments/c1"]
    # The tombstone names nothing, has no owner (so nobody can read it) and is
    # found again by its status.
    assert db.docs["dogs/d"] == {"status": "deleted", "deletedAt": NOW,
                                 "purgeHeldAt": NOW}
    assert "mapPins/d" not in db.docs
    assert outcome.held_comments == ["c1"]
    assert "reports/r1" in db.docs and "reports/r2" in db.docs


def test_an_open_report_on_the_dog_keeps_its_documents_but_hides_it_at_once():
    db = FakeDB()
    _dog(db, "d")
    db.put("reports/r1", targetType="dog", dogId="d", bodySnapshot="x",
           reason="personal-info")
    outcome = erase_dog(db, "d", now=NOW)
    assert outcome.held_by_dog_report and not outcome.finished
    assert db.docs["dogs/d"]["status"] == "deleted"
    assert db.docs["dogs/d"]["deletedAt"] == NOW
    # The owner can't read it any more (the rules let a registrant read their
    # own dog), but who it was stays on file for the review.
    assert "registeredBy" not in db.docs["dogs/d"]
    assert db.docs["dogs/d"]["deletedBy"] == "u-owner"
    assert db.docs["dogs/d"]["name"]
    assert len(_under(db, "d")) == 1 + 2 + 1 + 2
    assert "mapPins/d" not in db.docs


def test_a_report_on_a_comment_already_gone_holds_nothing():
    db = FakeDB()
    _dog(db, "d", comments=1)
    db.put("reports/r1", targetType="comment", dogId="d", commentId="gone",
           bodySnapshot="x", reason="spam")
    assert erase_dog(db, "d", now=NOW).finished
    assert _under(db, "d") == []


def test_big_dogs_are_deleted_in_batches_under_firestores_limit():
    db = FakeDB()
    _dog(db, "big", comments=900)
    erase_dog(db, "big", now=NOW)
    assert _under(db, "big") == []
    assert len(db.commits) == 3
    assert max(db.commits) <= BATCH_SIZE


def test_erase_dry_run_writes_nothing():
    db = FakeDB()
    _dog(db, "d")
    before = dict(db.docs)
    outcome = erase_dog(db, "d", now=NOW, dry_run=True)
    assert db.docs == before and db.commits == []
    assert outcome.deleted["photos"] == 2


# --- purge_deleted: the daily job ---------------------------------------------


def test_the_job_finishes_a_held_dog_once_its_report_is_handled():
    db = FakeDB()
    _dog(db, "d")
    db.put("reports/r1", targetType="comment", dogId="d", commentId="c1",
           bodySnapshot="x", reason="spam")
    erase_dog(db, "d", now=NOW - 3 * DAY)

    still = purge_deleted(db, now=NOW, dry_run=False, log=_quiet)
    assert _under(db, "d") == ["dogs/d", "dogs/d/comments/c1"]
    assert db.docs["dogs/d"] == {"status": "deleted", "deletedAt": NOW - 3 * DAY,
                                 "purgeHeldAt": NOW}
    assert not still.dogs[0].finished

    db.docs["reports/r1"]["handledAt"] = NOW
    done = purge_deleted(db, now=NOW + DAY, dry_run=False, log=_quiet)
    assert _under(db, "d") == []
    assert done.dogs[0].finished
    assert "reports/r1" in db.docs


def test_the_job_finishes_a_dog_held_by_its_own_report():
    db = FakeDB()
    _dog(db, "d")
    db.put("reports/r1", targetType="dog", dogId="d", bodySnapshot="x",
           reason="personal-info")
    erase_dog(db, "d", now=NOW - DAY)
    db.docs["reports/r1"]["handledAt"] = NOW
    purge_deleted(db, now=NOW, dry_run=False, log=_quiet)
    assert _under(db, "d") == []


def test_the_job_never_touches_active_or_archived_dogs_however_old():
    db = FakeDB()
    _dog(db, "active")
    _dog(db, "archived", status="archived", archivedAt=NOW - 400 * DAY)
    _dog(db, "legacy", status="archived")  # archived before archivedAt existed
    before = dict(db.docs)
    run = purge_deleted(db, now=NOW, dry_run=False, log=_quiet)
    assert db.docs == before
    assert run.dogs == []


def test_dry_run_writes_nothing_and_reports_what_it_would_do():
    db = FakeDB()
    _dog(db, "d", status="deleted", deletedAt=NOW - DAY)
    before = dict(db.docs)
    lines: list[str] = []
    run = purge_deleted(db, now=NOW, dry_run=True, log=lines.append)
    assert db.docs == before
    assert db.commits == []
    assert run.dogs[0].deleted["photos"] == 2
    assert any("would delete" in line for line in lines)
    assert "DRY RUN" in lines[-1]


def test_a_run_is_capped_and_says_more_remain():
    db = FakeDB()
    for i in range(5):
        _dog(db, f"d{i}", status="deleted", photos=0, comments=0, pin=False)
    lines: list[str] = []
    run = purge_deleted(db, now=NOW, dry_run=False, max_dogs=3, log=lines.append)
    assert len(run.dogs) == 3 and run.more_remain
    assert "more remain" in lines[-1]
    purge_deleted(db, now=NOW, dry_run=False, max_dogs=3, log=_quiet)
    assert not any(p.startswith("dogs/") for p in db.docs)


def test_logs_carry_ids_and_counts_never_names_or_notes():
    db = FakeDB()
    _dog(db, "d", status="deleted")
    lines: list[str] = []
    purge_deleted(db, now=NOW, dry_run=False, log=lines.append)
    text = "\n".join(lines)
    assert "d" in text
    for secret in ("Moti", "tea stall", "good boy", "aGVybw==", "u-owner"):
        assert secret not in text


# --- scan confirmations (ADR-0036) -------------------------------------------


def test_erase_deletes_the_dogs_scan_confirmations_and_no_others():
    db = FakeDB()
    _dog(db, "d")
    _dog(db, "neighbour")
    db.put("scanConfirmations/s1", dogId="d", answer="yes", status="approved", crop=b"x")
    db.put("scanConfirmations/s2", dogId="d", answer="no", status="approved")
    db.put("scanConfirmations/s3", dogId="neighbour", answer="yes", status="pending")
    outcome = erase_dog(db, "d", now=NOW)
    assert outcome.deleted["scanConfirmations"] == 2
    assert [p for p in db.docs if p.startswith("scanConfirmations/")] == ["scanConfirmations/s3"]


def test_a_guess_that_named_the_dog_is_cleared_in_picks_of_other_dogs():
    db = FakeDB()
    _dog(db, "d")
    pick = {"topDogId": "d", "topScore": 0.9, "shownCount": 3}
    db.put("scanConfirmations/own", dogId="d", answer="yes", pick=dict(pick))
    db.put("scanConfirmations/other", dogId="neighbour", answer="yes", pick=dict(pick))
    db.put("scanConfirmations/none", answer="none", pick=dict(pick))
    db.put("scanConfirmations/apart", answer="none", pick={**pick, "topDogId": "neighbour"})
    outcome = erase_dog(db, "d", now=NOW)
    assert outcome.deleted["scanConfirmations"] == 1 and outcome.deleted["pickGuesses"] == 2
    for conf_id in ("other", "none"):
        assert db.docs[f"scanConfirmations/{conf_id}"]["pick"] == {**pick, "topDogId": None}
    assert db.docs["scanConfirmations/apart"]["pick"]["topDogId"] == "neighbour"



def test_a_dog_held_by_a_report_still_loses_its_scan_confirmations():
    db = FakeDB()
    _dog(db, "d")
    db.put("reports/r1", targetType="dog", dogId="d")
    db.put("scanConfirmations/s1", dogId="d", answer="yes", status="approved", crop=b"x")
    erase_dog(db, "d", now=NOW)
    assert "scanConfirmations/s1" not in db.docs
