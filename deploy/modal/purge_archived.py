"""Deletes for good a dog archived 30 or more days ago (ADR-0027).

"Remove dog" in the app archives a dog at once and stamps ``archivedAt``; its
owner can restore it for 30 days. After that, this job (a daily Modal cron in
``snoutbook_ai.py``) hard-deletes, through the Admin SDK:

- everything under ``dogs/{dogId}``, at any depth (photos, nose prints,
  comments, and any subcollection added later),
- the dog's map pin ``mapPins/{dogId}``,
- and last the dog document itself.

Reports are the exception. A comment with an *open* report (a report with no
``handledAt``) is kept, and so is the dog document, stripped to a tombstone
that names nothing. The next day's run finds that tombstone again and finishes
once the report is handled. An open report on the dog itself holds the whole
dog. Reports themselves are not touched: they are the moderation trail and
expire on their own after a year.

The job never reads or logs names, notes or photos: only ids and counts.

It takes any Firestore client with the Admin SDK's shape, so the tests run it
on an in-memory fake.
"""

from __future__ import annotations

import datetime as dt
from collections import Counter
from collections.abc import Callable, Iterator
from dataclasses import dataclass, field
from typing import Any

PURGE_AFTER = dt.timedelta(days=30)
# Firestore allows 500 writes per batch; stay clear of it.
BATCH_SIZE = 400
# Dogs per run. A daily run catches up with any backlog over a few days.
MAX_DOGS = 50

try:  # the real filter when the Admin SDK is installed (the Modal image)
    from google.cloud.firestore_v1 import FieldFilter
except ImportError:  # tests: same attributes, nothing else needed

    @dataclass(frozen=True)
    class FieldFilter:  # type: ignore[no-redef]
        field_path: str
        op_string: str
        value: Any


@dataclass
class DogOutcome:
    dog_id: str
    deleted: Counter[str] = field(default_factory=Counter)
    held_comments: list[str] = field(default_factory=list)
    held_by_dog_report: bool = False

    @property
    def finished(self) -> bool:
        return not self.held_comments and not self.held_by_dog_report

    def line(self, dry_run: bool) -> str:
        verb = "would delete" if dry_run else "deleted"
        what = ", ".join(f"{n} {k}" for k, n in sorted(self.deleted.items()))
        if self.held_by_dog_report:
            return f"dog {self.dog_id}: held, open report on the dog; nothing {verb}"
        if self.held_comments:
            return (
                f"dog {self.dog_id}: {verb} {what or 'nothing'}; kept "
                f"{len(self.held_comments)} reported comment(s) and a tombstone"
            )
        return f"dog {self.dog_id}: {verb} {what}"


@dataclass
class PurgeRun:
    dry_run: bool
    cutoff: dt.datetime
    dogs: list[DogOutcome] = field(default_factory=list)
    skipped: list[str] = field(default_factory=list)
    more_remain: bool = False

    def summary(self) -> str:
        done = sum(1 for d in self.dogs if d.finished)
        docs = sum(sum(d.deleted.values()) for d in self.dogs)
        mode = "DRY RUN, nothing written" if self.dry_run else "live"
        tail = "; more remain for tomorrow" if self.more_remain else ""
        return (
            f"purge ({mode}): cutoff {self.cutoff.isoformat()}, "
            f"{len(self.dogs)} dog(s), {done} finished, "
            f"{len(self.dogs) - done} held, {docs} doc(s){tail}"
        )


def purge_archived(
    db: Any,
    *,
    now: dt.datetime | None = None,
    dry_run: bool = True,
    max_dogs: int = MAX_DOGS,
    log: Callable[[str], None] = print,
) -> PurgeRun:
    """Hard-delete dogs archived at least [PURGE_AFTER] before [now]."""
    now = now or dt.datetime.now(dt.timezone.utc)
    cutoff = now - PURGE_AFTER
    run = PurgeRun(dry_run=dry_run, cutoff=cutoff)
    query = (
        db.collection("dogs")
        .where(filter=FieldFilter("status", "==", "archived"))
        .where(filter=FieldFilter("archivedAt", "<=", cutoff))
        .limit(max_dogs + 1)
    )
    snaps = list(query.stream())
    run.more_remain = len(snaps) > max_dogs
    for snap in snaps[:max_dogs]:
        data = snap.to_dict() or {}
        archived_at = data.get("archivedAt")
        # Belt and braces: never trust the query alone with a hard delete.
        if data.get("status") != "archived" or not isinstance(
            archived_at, dt.datetime
        ) or archived_at > cutoff:
            run.skipped.append(snap.id)
            log(f"dog {snap.id}: skipped, not archived for 30 days")
            continue
        outcome = _purge_dog(db, snap, archived_at, now, dry_run)
        run.dogs.append(outcome)
        log(outcome.line(dry_run))
    log(run.summary())
    return run


def _open_reports(db: Any, dog_id: str) -> tuple[set[str], bool]:
    """Comment ids with an open report, and whether the dog itself has one."""
    comments: set[str] = set()
    dog = False
    query = db.collection("reports").where(
        filter=FieldFilter("dogId", "==", dog_id)
    )
    for snap in query.stream():
        report = snap.to_dict() or {}
        if report.get("handledAt") is not None:
            continue
        if report.get("targetType") == "comment" and report.get("commentId"):
            comments.add(report["commentId"])
        elif report.get("targetType") == "dog":
            dog = True
    return comments, dog


def _subtree(ref: Any, keep: Callable[[Any], bool]) -> Iterator[Any]:
    """Every document under [ref] at any depth, skipping kept ones and their
    own subtrees."""
    for collection in ref.collections():
        for snap in collection.stream():
            child = snap.reference
            if keep(child):
                continue
            yield from _subtree(child, keep)
            yield child


def _purge_dog(
    db: Any,
    snap: Any,
    archived_at: dt.datetime,
    now: dt.datetime,
    dry_run: bool,
) -> DogOutcome:
    dog_id = snap.id
    dog_ref = snap.reference
    outcome = DogOutcome(dog_id)
    held, dog_reported = _open_reports(db, dog_id)
    if dog_reported:
        outcome.held_by_dog_report = True
        return outcome

    def keep(ref: Any) -> bool:
        return ref.parent.id == "comments" and ref.parent.parent.id == dog_id \
            and ref.id in held

    doomed = list(_subtree(dog_ref, keep))
    pin = db.collection("mapPins").document(dog_id)
    if pin.get().exists:
        doomed.append(pin)
    # A reported comment that no longer exists holds nothing.
    outcome.held_comments = sorted(
        cid for cid in held
        if dog_ref.collection("comments").document(cid).get().exists
    )
    for ref in doomed:
        outcome.deleted[ref.parent.id] += 1

    tombstone = None
    if outcome.finished:
        outcome.deleted["dogs"] += 1
    else:
        # Nothing that names or shows the dog survives; the query still finds
        # it tomorrow (status and archivedAt are kept).
        tombstone = {
            "status": "archived",
            "archivedAt": archived_at,
            "purgeHeldAt": now,
        }

    if dry_run:
        return outcome

    writes: list[tuple[str, Any]] = [("delete", r) for r in doomed]
    if tombstone is not None:
        writes.append(("set", dog_ref))
    else:
        writes.append(("delete", dog_ref))
    for start in range(0, len(writes), BATCH_SIZE):
        batch = db.batch()
        for kind, ref in writes[start : start + BATCH_SIZE]:
            if kind == "delete":
                batch.delete(ref)
            else:
                batch.set(ref, tombstone)
        batch.commit()
    return outcome
