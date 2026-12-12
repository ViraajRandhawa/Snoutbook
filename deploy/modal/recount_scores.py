"""Nightly recount of the pack board (ADR-0031).

Scores are kept up to date as meets and adds happen, but some changes only show
in the records: a dog archived, deleted or handed to "a neighbor" stops
counting, a race between two requests can lose an increment, and a display
name can change. Every night this recomputes each score from the records and
writes only the ones that differ.

What counts, the same rules as ``scoreboard.py``:

- an add (``adds/{dogId}``, ``counted`` true) while that dog is still active and
  still registered by the person who added it;
- a meet (``meets/{uid}_{dogId}``) while that dog is still active: 5 points, or
  15 for the first person ever to meet it, and 3 for whoever registers the dog
  now. A meet that came from a pick (it carries a ``scanId``, ADR-0038) counts only
  while that pick is there, names that dog and hasn't been rejected by the reviewer;
  the 30-day auto-reject doesn't take it back;
- this week's numbers are the records stamped with this week.

A score whose person no longer exists and who has nothing left to count is
deleted.

The dog board (ADR-0044) is not recounted (nothing keeps who picked a dog for
longer than a week), only tidied: a dog's score follows its name and kind, and
goes when the dog is archived or gone. Scan days older than ``SCAN_DAYS_KEPT``
(the once-a-day guard and "others this week" need this week's only) and push
limits older than ``PUSH_LIMITS_KEPT`` are deleted, so a deleted account's scan
days are gone within ``SCAN_DAYS_KEPT`` too. Reads: every dog, meet, add and score, plus each scored person's user
document (for their name, and to see they still exist). Fine at Snoutbook's size; see ADR-0031 for when it
stops being.
"""

from __future__ import annotations

import datetime as dt
from collections import Counter, defaultdict
from dataclasses import dataclass
from typing import Any

from scoreboard import (
    ADD,
    FIRST_MEET,
    MEET,
    MET_YOUR_DOG,
    FieldFilter,
    board_name,
    dog_board_fields,
    dog_on_board,
    named,
    week_key,
)

BATCH_SIZE = 400
SCAN_DAYS_KEPT = dt.timedelta(days=8)
PUSH_LIMITS_KEPT = dt.timedelta(days=2)
NUMBERS = ("points", "met", "added", "weekPoints", "weekMet", "weekAdded")


@dataclass
class RecountReport:
    dry_run: bool
    scores: int = 0
    changed: int = 0
    deleted: int = 0
    dogs: int = 0
    dogs_changed: int = 0
    dogs_deleted: int = 0
    scan_days_pruned: int = 0
    push_limits_pruned: int = 0

    def summary(self) -> str:
        mode = "DRY RUN, nothing written" if self.dry_run else "live"
        return (
            f"recount_scores ({mode}): {self.scores} score(s), {self.changed} changed, "
            f"{self.deleted} deleted; {self.dogs} dog score(s), {self.dogs_changed} "
            f"changed, {self.dogs_deleted} deleted; {self.scan_days_pruned} scan day(s) "
            f"and {self.push_limits_pruned} push limit(s) pruned"
        )


def _counts(dog: dict[str, Any] | None) -> bool:
    return dog is not None and dog.get("status", "active") == "active"


def _standing_picks(db: Any) -> set[tuple[str, str, str]]:
    """(scanId, uid, dogId) of every pick that still earns its meet: stored, and not
    rejected by a person. Projected: the documents carry crops."""
    query = (
        db.collection("scanConfirmations")
        .where(filter=FieldFilter("answer", "==", "yes"))
        .select(["confirmerUid", "dogId", "status", "reviewedBy"])
    )
    standing = set()
    for snap in query.stream():
        c = snap.to_dict() or {}
        if c.get("status") == "rejected" and c.get("reviewedBy") != "auto":
            continue
        standing.add((snap.id, c.get("confirmerUid"), c.get("dogId")))
    return standing


def all_dogs(db: Any) -> dict[str, dict[str, Any]]:
    return {snap.id: snap.to_dict() or {} for snap in db.collection("dogs").stream()}


def tally(
    db: Any, now: dt.datetime, dogs: dict[str, dict[str, Any]] | None = None
) -> dict[str, Counter[str]]:
    """Every person's numbers, from the records alone."""
    dogs = all_dogs(db) if dogs is None else dogs
    week = week_key(now)
    totals: dict[str, Counter[str]] = defaultdict(Counter)

    def credit(uid: str, when: str | None, *, points: int, met: int = 0, added: int = 0) -> None:
        for name, n in (("points", points), ("met", met), ("added", added)):
            totals[uid][name] += n
            if when == week:
                totals[uid]["week" + name.capitalize()] += n

    for snap in db.collection("adds").stream():
        a = snap.to_dict() or {}
        dog = dogs.get(a.get("dogId", ""))
        added_it = dog is not None and dog.get("registeredBy") == a.get("uid")
        if a.get("counted") and _counts(dog) and added_it:
            credit(a["uid"], a.get("week"), points=ADD, added=1)

    meets = [snap.to_dict() or {} for snap in db.collection("meets").stream()]
    picks = _standing_picks(db) if any(m.get("scanId") for m in meets) else set()
    for m in meets:
        dog = dogs.get(m.get("dogId", ""))
        uid = m.get("uid")
        if not uid or not _counts(dog) or not dog:
            continue
        if m.get("scanId") and (m["scanId"], uid, m["dogId"]) not in picks:
            continue
        credit(uid, m.get("week"), points=MEET + (FIRST_MEET if m.get("first") else 0), met=1)
        owner = dog.get("registeredBy")
        if owner and owner != uid:
            credit(owner, m.get("week"), points=MET_YOUR_DOG)
    return totals


def recount_scores(
    db: Any, *, now: dt.datetime | None = None, dry_run: bool = True
) -> RecountReport:
    now = now or dt.datetime.now(dt.UTC)
    dogs = all_dogs(db)
    totals = tally(db, now, dogs)
    old = {snap.id: snap.to_dict() or {} for snap in db.collection("scores").stream()}
    report = RecountReport(dry_run=dry_run)
    writes: list[tuple[str, Any, dict[str, Any] | None]] = []

    for uid in sorted(set(old) | set(totals)):
        before = old.get(uid, {})
        ref = db.collection("scores").document(uid)
        user_snap = db.collection("users").document(uid).get() if uid in old else None
        gone = user_snap is not None and not user_snap.exists
        if gone and not totals.get(uid):
            writes.append(("delete", ref, None))
            report.deleted += 1
            continue
        report.scores += 1
        after = {k: v for k, v in before.items() if k not in NUMBERS}
        after.update({k: int(totals[uid][k]) for k in NUMBERS})
        after["weekKey"] = week_key(now)
        if user_snap is None:  # a score made by this recount: read the name now
            user_snap = db.collection("users").document(uid).get()
        user = (user_snap.to_dict() or {}) if user_snap.exists else {}
        after = named(after, board_name(uid, user))  # R12: a real name or none
        if {k: v for k, v in after.items() if k != "updatedAt"} != {
            k: v for k, v in before.items() if k != "updatedAt"
        }:
            after["updatedAt"] = now
            writes.append(("set", ref, after))
            report.changed += 1

    writes += dog_board_upkeep(db, now, dogs, report)

    if not dry_run:
        for start in range(0, len(writes), BATCH_SIZE):
            batch = db.batch()
            for kind, ref, payload in writes[start : start + BATCH_SIZE]:
                if kind == "delete":
                    batch.delete(ref)
                else:
                    batch.set(ref, payload)
            batch.commit()
    print(report.summary())
    return report


def dog_board_upkeep(
    db: Any, now: dt.datetime, dogs: dict[str, dict[str, Any]], report: RecountReport
) -> list[tuple[str, Any, dict[str, Any] | None]]:
    """The dog board's writes (ADR-0044): names and kinds kept current, archived
    and gone dogs dropped, old scan days and push limits deleted."""
    writes: list[tuple[str, Any, dict[str, Any] | None]] = []
    for snap in db.collection("dogScores").stream():
        before, dog = snap.to_dict() or {}, dogs.get(snap.id)
        ref = db.collection("dogScores").document(snap.id)
        if not dog_on_board(dog):
            writes.append(("delete", ref, None))
            report.dogs_deleted += 1
            continue
        report.dogs += 1
        fields = dog_board_fields(dog)
        if any(before.get(k) != v for k, v in fields.items()):
            writes.append(("set", ref, {**before, **fields, "updatedAt": now}))
            report.dogs_changed += 1
    for name, kept, counter in (
        ("dogScanDays", SCAN_DAYS_KEPT, "scan_days_pruned"),
        ("pushLimits", PUSH_LIMITS_KEPT, "push_limits_pruned"),
    ):
        old = db.collection(name).where(filter=FieldFilter("at", "<", now - kept)).select([])
        for snap in old.stream():
            writes.append(("delete", db.collection(name).document(snap.id), None))
            setattr(report, counter, getattr(report, counter) + 1)
    return writes
