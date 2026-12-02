"""Erase one dog for good (ADR-0030). One routine, two callers.

- ``DELETE /v1/dogs/{dogId}`` (``app/api/dogs.py``) runs it the moment the owner
  confirms "Delete for good".
- The daily Modal job (``deploy/modal/purge_deleted.py``) runs it again on any
  dog an open report held back, and finishes it once the report is handled.

Through the Admin SDK it deletes:

- everything under ``dogs/{dogId}``, at any depth (photos, nose prints,
  comments, and any subcollection added later),
- the dog's map pin ``mapPins/{dogId}``,
- its pack-board records, ``meets`` of it and ``adds/{dogId}`` (ADR-0031); the
  points they earned fall away at the nightly recount,
- every ``scanConfirmations`` of it, crops and learned vectors with them
  (ADR-0036); the service's listener drops the learned photos. A "none of these"
  that was linked to this dog (``newDogId``, ADR-0038) goes too,
- and last the dog document itself.

Reports are the exception (kept from ADR-0027). A comment with an *open* report
(no ``handledAt``) is kept, and the dog document becomes a tombstone that names
nothing: ``{status: 'deleted', deletedAt, purgeHeldAt}``. An open report on the
dog itself keeps the dog's documents as evidence, but the dog is marked
``deleted``, its ``registeredBy`` moves to ``deletedBy`` and its pin goes at
once, so nobody (its owner included) sees it again: firestore.rules lets a
registrant read their own dog whatever its status, and this dog no longer has
one. Reports themselves are never touched.

It never reads or logs names, notes or photos: only ids and counts.

Standalone on purpose: no ``app`` imports, so the Modal purge image carries it
as a single file, and it takes any client with the Admin SDK's shape so the
tests run it on an in-memory fake.
"""

# ruff: noqa: ANN401 — takes the Admin SDK client or the tests' fake; both duck-typed.
from __future__ import annotations

import datetime as dt
from collections import Counter
from collections.abc import Callable, Iterator
from dataclasses import dataclass, field
from typing import Any

DELETED = "deleted"
# Firestore allows 500 writes per batch; stay clear of it.
BATCH_SIZE = 400

try:  # the real filter when the Admin SDK is installed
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
            return (
                f"dog {self.dog_id}: held, open report on the dog; marked deleted, "
                f"{verb} {what or 'nothing else'}"
            )
        if self.held_comments:
            return (
                f"dog {self.dog_id}: {verb} {what or 'nothing'}; kept "
                f"{len(self.held_comments)} reported comment(s) and a tombstone"
            )
        return f"dog {self.dog_id}: {verb} {what or 'nothing (already gone)'}"


def open_reports(db: Any, dog_id: str) -> tuple[set[str], bool]:
    """Comment ids with an open report, and whether the dog itself has one."""
    comments: set[str] = set()
    dog = False
    query = db.collection("reports").where(filter=FieldFilter("dogId", "==", dog_id))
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
    """Every document under [ref] at any depth, deepest first, skipping kept
    ones and their own subtrees."""
    for collection in ref.collections():
        for snap in collection.stream():
            child = snap.reference
            if keep(child):
                continue
            yield from _subtree(child, keep)
            yield child


def erase_dog(
    db: Any,
    dog_id: str,
    *,
    now: dt.datetime | None = None,
    dry_run: bool = False,
) -> DogOutcome:
    """Delete [dog_id] and everything that belongs to it, except what an open
    report holds. Idempotent: a second run finishes what the first held."""
    now = now or dt.datetime.now(dt.UTC)
    dog_ref = db.collection("dogs").document(dog_id)
    snap = dog_ref.get()
    data = (snap.to_dict() or {}) if snap.exists else {}
    deleted_at = data.get("deletedAt")
    if data.get("status") != DELETED or not isinstance(deleted_at, dt.datetime):
        deleted_at = now
    stamp = {"status": DELETED, "deletedAt": deleted_at, "purgeHeldAt": now}

    outcome = DogOutcome(dog_id)
    writes: list[tuple[str, Any, dict[str, Any] | None]] = []

    # The pin goes whatever happens: it is a location, never evidence.
    pin = db.collection("mapPins").document(dog_id)
    if pin.get().exists:
        writes.append(("delete", pin, None))
        outcome.deleted["mapPins"] += 1

    # Pack-board records go whatever happens too: they are points, not evidence.
    board = list(db.collection("meets").where(filter=FieldFilter("dogId", "==", dog_id)).stream())
    add = db.collection("adds").document(dog_id)
    if add.get().exists:
        board.append(add.get())
    # So do scan confirmations (ADR-0036): crops of the dog, not evidence.
    board += (
        db.collection("scanConfirmations").where(filter=FieldFilter("dogId", "==", dog_id)).stream()
    )
    board += (
        db.collection("scanConfirmations")
        .where(filter=FieldFilter("newDogId", "==", dog_id))
        .stream()
    )
    for b in board:
        writes.append(("delete", b.reference, None))
        outcome.deleted[b.reference.parent.id] += 1

    # Other people's picks of other dogs stay, but their guess may have named this one.
    gone = {b.reference.id for b in board}
    for snap_ in (
        db.collection("scanConfirmations")
        .where(filter=FieldFilter("pick.topDogId", "==", dog_id))
        .stream()
    ):
        if snap_.reference.id not in gone:
            writes.append(("update", snap_.reference, {"pick.topDogId": None}))
            outcome.deleted["pickGuesses"] += 1

    held, dog_reported = open_reports(db, dog_id)
    if dog_reported:
        outcome.held_by_dog_report = True
        if snap.exists:
            kept = {k: v for k, v in data.items() if k != "registeredBy"}
            if data.get("registeredBy"):
                kept["deletedBy"] = data["registeredBy"]
            writes.append(("set", dog_ref, {**kept, **stamp}))
    else:

        def keep(ref: Any) -> bool:
            return ref.parent.id == "comments" and ref.parent.parent.id == dog_id and ref.id in held

        doomed = list(_subtree(dog_ref, keep))
        for ref in doomed:
            outcome.deleted[ref.parent.id] += 1
        writes[:0] = [("delete", r, None) for r in doomed]
        # A reported comment that no longer exists holds nothing.
        outcome.held_comments = sorted(
            cid for cid in held if dog_ref.collection("comments").document(cid).get().exists
        )
        if outcome.finished:
            if snap.exists:
                outcome.deleted["dogs"] += 1
            writes.append(("delete", dog_ref, None))
        else:
            # Nothing that names or shows the dog survives; the daily job
            # finds the tombstone by its status and finishes it later.
            writes.append(("set", dog_ref, stamp))

    if dry_run:
        return outcome
    for start in range(0, len(writes), BATCH_SIZE):
        batch = db.batch()
        for kind, ref, payload in writes[start : start + BATCH_SIZE]:
            if kind == "delete":
                batch.delete(ref)
            elif kind == "set":
                batch.set(ref, payload)
            else:
                batch.update(ref, payload)
        batch.commit()
    return outcome
