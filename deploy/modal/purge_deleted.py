"""Finishes deleting dogs an open report held back (ADR-0029).

"Delete for good" in the app erases a dog at once through the AI service
(``DELETE /v1/dogs/{dogId}``), using ``dog_purge.erase_dog``. The one thing it
may leave is a dog with an open report: the reported comment, or the reported
dog's documents, stay as evidence and the dog is marked ``status: 'deleted'``
so nobody sees it. This daily job (a Modal cron in ``snoutbook_ai.py``) runs
the same routine on every such dog and finishes it once its reports are
handled.

Archived dogs are never touched: since ADR-0029 an archived dog is kept in its
owner's Archive until they restore or delete it. (The 30-day purge of archived
dogs, ADR-0027, is retired.)

The job never reads or logs names, notes or photos: only ids and counts.
"""

from __future__ import annotations

import datetime as dt
from collections.abc import Callable
from dataclasses import dataclass, field
from typing import Any

from dog_purge import BATCH_SIZE, DELETED, DogOutcome, FieldFilter, erase_dog

__all__ = ["BATCH_SIZE", "MAX_DOGS", "PurgeRun", "purge_deleted"]

# Dogs per run. A daily run catches up with any backlog over a few days.
MAX_DOGS = 50


@dataclass
class PurgeRun:
    dry_run: bool
    dogs: list[DogOutcome] = field(default_factory=list)
    skipped: list[str] = field(default_factory=list)
    more_remain: bool = False

    def summary(self) -> str:
        done = sum(1 for d in self.dogs if d.finished)
        docs = sum(sum(d.deleted.values()) for d in self.dogs)
        mode = "DRY RUN, nothing written" if self.dry_run else "live"
        tail = "; more remain for tomorrow" if self.more_remain else ""
        return (
            f"purge ({mode}): {len(self.dogs)} held dog(s), {done} finished, "
            f"{len(self.dogs) - done} still held, {docs} doc(s){tail}"
        )


def purge_deleted(
    db: Any,
    *,
    now: dt.datetime | None = None,
    dry_run: bool = True,
    max_dogs: int = MAX_DOGS,
    log: Callable[[str], None] = print,
) -> PurgeRun:
    """Run [erase_dog] on every dog still marked deleted."""
    now = now or dt.datetime.now(dt.timezone.utc)
    run = PurgeRun(dry_run=dry_run)
    query = (
        db.collection("dogs")
        .where(filter=FieldFilter("status", "==", DELETED))
        .limit(max_dogs + 1)
    )
    snaps = list(query.stream())
    run.more_remain = len(snaps) > max_dogs
    for snap in snaps[:max_dogs]:
        # Belt and braces: never trust the query alone with a hard delete.
        if (snap.to_dict() or {}).get("status") != DELETED:
            run.skipped.append(snap.id)
            log(f"dog {snap.id}: skipped, not marked deleted")
            continue
        outcome = erase_dog(db, snap.id, now=now, dry_run=dry_run)
        run.dogs.append(outcome)
        log(outcome.line(dry_run))
    log(run.summary())
    return run
