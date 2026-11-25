"""Daily upkeep of scan confirmations (ADR-0036 § 5). A Modal cron in
``snoutbook_ai.py``.

1. A non-owner's "yes" nobody reviewed within 30 days is auto-rejected:
   ``status: 'rejected'``, ``reviewedBy: 'auto'``, ``reviewedAt``, and its crop
   is removed, exactly what a reviewer's reject leaves.
2. A "yes" whose ``ownerUid`` is no longer its dog's ``registeredBy`` is
   deleted, crop and learned vector with it: the owner deleted their account
   (the app de-attributes their dogs first) or the dog is a tombstone. The
   confirmer's own copies go with their account deletion in the app; a deleted
   dog's go at once with ``erase_dog``.
3. A ``scanReceipts`` document more than an hour past its ``expireAt`` is
   deleted. This is the fallback for the TTL policy on ``expireAt``, which
   Firestore refuses while the project has billing disabled; once billing
   exists, TTL deletes them first and this step finds nothing. A receipt holds
   the scanner's uid and per-dog scores, so it must not outlive its 24 hours by
   much.

It never reads or logs crops, names or uids: only document ids and counts.
All three steps share one ``MAX_DOCS`` cap per run.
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
    "PENDING_DAYS",
    "RECEIPT_GRACE",
    "ExpireRun",
    "expire_confirmations",
]

PENDING_DAYS = 30
# Writes per run; a daily run catches up with any backlog over a few days.
MAX_DOCS = 2000
BATCH_SIZE = 400
# A receipt goes this long after its expireAt: TTL would normally have taken it.
RECEIPT_GRACE = dt.timedelta(hours=1)


@dataclass
class ExpireRun:
    dry_run: bool
    rejected: int = 0
    orphans_deleted: int = 0
    receipts_deleted: int = 0
    more_remain: bool = False

    def summary(self) -> str:
        mode = "DRY RUN, nothing written" if self.dry_run else "live"
        verb = "would" if self.dry_run else "did"
        tail = "; more remain for tomorrow" if self.more_remain else ""
        return (
            f"confirmations ({mode}): {verb} auto-reject {self.rejected} pending "
            f"older than {PENDING_DAYS} days, {verb} delete {self.orphans_deleted} "
            f"whose dog has another owner or none, {verb} delete "
            f"{self.receipts_deleted} expired scan receipts{tail}"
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
    confirmations = db.collection("scanConfirmations")
    # confId -> write; a delete (step 2) replaces a reject (step 1).
    planned: dict[str, tuple[str, Any, dict[str, Any] | None]] = {}

    # 1. Stale pending. Index: (status, createdAt).
    cutoff = now - dt.timedelta(days=PENDING_DAYS)
    stale = list(
        confirmations.where(filter=FieldFilter("status", "==", "pending"))
        .where(filter=FieldFilter("createdAt", "<", cutoff))
        .limit(max_docs + 1)
        .stream()
    )
    run.more_remain = len(stale) > max_docs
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

    # 2. Orphans: every "yes" (the ones carrying a crop or a learned vector)
    # whose dog's registrant is not its ownerUid. Index: answer (single field).
    # Projected to two fields: the documents hold crops up to 150 KB each.
    owners: dict[str, str | None] = {}
    yeses = confirmations.where(filter=FieldFilter("answer", "==", "yes")).select(
        ["dogId", "ownerUid"]
    )
    for snap in yeses.stream():
        data = snap.to_dict() or {}
        dog_id = data.get("dogId")
        if not isinstance(dog_id, str) or not dog_id:
            continue
        if dog_id not in owners:
            dog = db.collection("dogs").document(dog_id).get()
            owners[dog_id] = (dog.to_dict() or {}).get("registeredBy") if dog.exists else None
        if owners[dog_id] is not None and owners[dog_id] == data.get("ownerUid"):
            continue
        if snap.id not in planned and len(planned) >= max_docs:
            run.more_remain = True
            break
        planned[snap.id] = ("delete", snap.reference, None)

    writes = list(planned.values())
    run.rejected = sum(1 for kind, _, _ in writes if kind == "update")
    run.orphans_deleted = len(writes) - run.rejected

    # 3. Expired receipts (the TTL fallback). Single-field index on expireAt
    # (automatic); projected so the uid and scores are never read.
    room = max_docs - len(writes)
    if room <= 0:
        run.more_remain = True
    else:
        receipts = list(
            db.collection("scanReceipts")
            .where(filter=FieldFilter("expireAt", "<", now - RECEIPT_GRACE))
            .select(["expireAt"])
            .limit(room + 1)
            .stream()
        )
        if len(receipts) > room:
            run.more_remain = True
        for snap in receipts[:room]:
            writes.append(("delete", snap.reference, None))
            run.receipts_deleted += 1
    if not dry_run:
        _commit(db, writes)
    log(run.summary())
    return run
