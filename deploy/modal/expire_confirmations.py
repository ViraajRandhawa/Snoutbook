"""Upkeep of scan confirmations (ADR-0036 § 5). A Modal cron in
``snoutbook_upkeep.py``, an app of its own so that it keeps running after the
spend guard stops the scanner.

1. A ``scanReceipts`` document more than an hour past its ``expireAt`` is
   deleted. This is the fallback for the TTL policy on ``expireAt``, which
   Firestore refuses while the project has billing disabled; once billing
   exists, TTL deletes them first and this step finds nothing. A receipt holds
   the scanner's uid and per-dog scores, so it must not outlive its 24 hours by
   much.
2. A ``pendingMeets`` document (the dogs one scan offered one person) more than
   an hour old is deleted; it is of use for ten minutes.
3. A non-owner's "yes" nobody reviewed within 30 days is auto-rejected:
   ``status: 'rejected'``, ``reviewedBy: 'auto'``, ``reviewedAt``, and its crop
   is removed, exactly what a reviewer's reject leaves.
4. A "yes" whose ``ownerUid`` is no longer its dog's ``registeredBy`` is
   deleted, crop and learned vector with it: the owner deleted their account
   (the app de-attributes their dogs first) or the dog is a tombstone. The
   confirmer's own copies go with their account deletion in the app; a deleted
   dog's go at once with ``erase_dog``. An owner's own plain "yes" is created
   approved, so no review removes its crop: from the cutoff on it teaches nothing
   (ADR-0040) and this step removes it.

It never reads or logs crops, names or uids: only document ids and counts.
Steps 1 and 2 each have a ``MAX_EXPIRED`` cap, 3 and 4 share ``MAX_DOCS``.
Standalone, no ``app`` imports, so the Modal purge image carries it as one file
and the tests run it on the in-memory fake.
"""

from __future__ import annotations

import datetime as dt
from collections.abc import Callable
from dataclasses import dataclass
from typing import Any

try:  # the real filter and sentinel when the Admin SDK is installed
    from google.cloud.firestore_v1 import DELETE_FIELD, FieldFilter
except ImportError:  # tests: same attributes, nothing else needed

    @dataclass(frozen=True)
    class FieldFilter:  # type: ignore[no-redef]
        field_path: str
        op_string: str
        value: Any

    DELETE_FIELD = object()  # type: ignore[assignment]

__all__ = [
    "BATCH_SIZE",
    "MAX_DOCS",
    "MAX_EXPIRED",
    "OFFER_GRACE",
    "PENDING_DAYS",
    "PLAIN_ANSWERS_CUTOFF",
    "RECEIPT_GRACE",
    "ExpireRun",
    "expire_confirmations",
]

PENDING_DAYS = 30
# Writes per run; a daily run catches up with any backlog over a few days.
MAX_DOCS = 2000
BATCH_SIZE = 400
# Receipts, and offers, deleted per run: each has this much of its own.
MAX_EXPIRED = 4000
# A copy of app.pipeline.confirmations.PLAIN_ANSWERS_CUTOFF (a test keeps them equal).
PLAIN_ANSWERS_CUTOFF = dt.datetime(2026, 12, 2, 3, 41, tzinfo=dt.timezone.utc)
# An offer is good for ten minutes (scoreboard.OFFER_TTL).
OFFER_GRACE = dt.timedelta(hours=1)
YES_FIELDS = [
    "dogId",
    "ownerUid",
    "status",
    "createdAt",
    "pick.shownCount",
    "trainingOk",
    "learned.modelId",
    "cropRemovedAt",
]
# A receipt goes this long after its expireAt: TTL would normally have taken it.
RECEIPT_GRACE = dt.timedelta(hours=1)


@dataclass
class ExpireRun:
    dry_run: bool
    rejected: int = 0
    orphans_deleted: int = 0
    crops_removed: int = 0
    receipts_deleted: int = 0
    offers_deleted: int = 0
    more_remain: bool = False

    def summary(self) -> str:
        mode = "DRY RUN, nothing written" if self.dry_run else "live"
        verb = "would" if self.dry_run else "did"
        tail = "; more remain for tomorrow" if self.more_remain else ""
        return (
            f"confirmations ({mode}): {verb} auto-reject {self.rejected} pending "
            f"older than {PENDING_DAYS} days, {verb} delete {self.orphans_deleted} "
            f"whose dog has another owner or none, {verb} delete "
            f"{self.receipts_deleted} expired scan receipts and {self.offers_deleted} "
            f"old offers, {verb} remove {self.crops_removed} crops that teach nothing{tail}"
        )


def _commit(db: Any, writes: list[tuple[str, Any, dict[str, Any] | None]]) -> None:
    for start in range(0, len(writes), BATCH_SIZE):
        batch = db.batch()
        for kind, ref, payload in writes[start : start + BATCH_SIZE]:
            if kind == "delete":
                batch.delete(ref)
            else:
                batch.update(ref, payload)
        batch.commit()


def _delete_older(
    db: Any, run: ExpireRun, name: str, field: str, before: dt.datetime, *, dry_run: bool
) -> int:
    """Delete up to MAX_EXPIRED documents of [name] whose [field] is before [before].
    Single-field index (automatic); projected so uids and scores are never read."""
    found = list(
        db.collection(name)
        .where(filter=FieldFilter(field, "<", before))
        .select([field])
        .limit(MAX_EXPIRED + 1)
        .stream()
    )
    if len(found) > MAX_EXPIRED:
        run.more_remain = True
    writes: list[tuple[str, Any, dict[str, Any] | None]] = [
        ("delete", snap.reference, None) for snap in found[:MAX_EXPIRED]
    ]
    if not dry_run:
        _commit(db, writes)
    return len(writes)


def _crop_unused(data: dict[str, Any]) -> bool:
    """An approved plain "yes" from after the cutoff, which is never learned. Older
    ones keep theirs: what happens to those is the owner's decision (ADR-0040)."""
    created = data.get("createdAt")
    return (
        data.get("status") == "approved"
        and "pick" not in data
        and data.get("trainingOk") is not True
        and "learned" not in data
        and "cropRemovedAt" not in data
        and isinstance(created, dt.datetime)
        and created >= PLAIN_ANSWERS_CUTOFF
    )


def expire_confirmations(
    db: Any,
    *,
    now: dt.datetime | None = None,
    dry_run: bool = True,
    max_docs: int = MAX_DOCS,
    log: Callable[[str], None] = print,
) -> ExpireRun:
    now = now or dt.datetime.now(dt.timezone.utc)
    run = ExpireRun(dry_run=dry_run)

    # First, and under caps of their own: the receipts are the only record of what a
    # person saw where, and the privacy policy gives them about a day. Nothing the
    # confirmations need may hold them back.
    run.receipts_deleted = _delete_older(
        db, run, "scanReceipts", "expireAt", now - RECEIPT_GRACE, dry_run=dry_run
    )
    run.offers_deleted = _delete_older(
        db, run, "pendingMeets", "at", now - OFFER_GRACE, dry_run=dry_run
    )

    confirmations = db.collection("scanConfirmations")
    # confId -> write; a delete (step 4) replaces a reject (step 3) or a crop removal.
    planned: dict[str, tuple[str, Any, dict[str, Any] | None]] = {}

    # 3. Stale pending. Index: (status, createdAt).
    cutoff = now - dt.timedelta(days=PENDING_DAYS)
    stale = list(
        confirmations.where(filter=FieldFilter("status", "==", "pending"))
        .where(filter=FieldFilter("createdAt", "<", cutoff))
        .limit(max_docs + 1)
        .stream()
    )
    run.more_remain = run.more_remain or len(stale) > max_docs
    for snap in stale[:max_docs]:
        data = snap.to_dict() or {}
        created = data.get("createdAt")
        # Belt and braces: never trust the query alone.
        if data.get("status") != "pending" or not (isinstance(created, dt.datetime) and created < cutoff):
            continue
        planned[snap.id] = (
            "update",
            snap.reference,
            {"status": "rejected", "reviewedBy": "auto", "reviewedAt": now, "crop": DELETE_FIELD},
        )

    # 4. Every "yes" (the ones carrying a crop or a learned vector): delete it when
    # its dog's registrant is not its ownerUid, else drop a crop it has no use for.
    # Index: answer (single field). Projected: the documents hold crops up to 150 KB.
    owners: dict[str, str | None] = {}
    yeses = confirmations.where(filter=FieldFilter("answer", "==", "yes")).select(YES_FIELDS)
    for snap in yeses.stream():
        data = snap.to_dict() or {}
        dog_id = data.get("dogId")
        if not isinstance(dog_id, str) or not dog_id:
            continue
        if dog_id not in owners:
            dog = db.collection("dogs").document(dog_id).get()
            owners[dog_id] = (dog.to_dict() or {}).get("registeredBy") if dog.exists else None
        if owners[dog_id] is not None and owners[dog_id] == data.get("ownerUid"):
            if not _crop_unused(data):
                continue
            write: tuple[str, Any, dict[str, Any] | None] = (
                "update",
                snap.reference,
                {"crop": DELETE_FIELD, "cropRemovedAt": now},
            )
        else:
            write = ("delete", snap.reference, None)
        if snap.id not in planned and len(planned) >= max_docs:
            run.more_remain = True
            break
        planned[snap.id] = write

    writes = list(planned.values())
    run.orphans_deleted = sum(1 for kind, _, _ in writes if kind == "delete")
    run.crops_removed = sum(1 for _, _, data in writes if data and "cropRemovedAt" in data)
    run.rejected = len(writes) - run.orphans_deleted - run.crops_removed
    if not dry_run:
        _commit(db, writes)
    log(run.summary())
    return run
