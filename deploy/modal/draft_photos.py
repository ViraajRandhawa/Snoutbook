"""Draft photos left behind (ADR-0045). Runs in ``snoutbook_upkeep.py`` after the
scan confirmations and the account leftovers.

The registration wizard sends each photo as it is picked, as a draft photo doc
(``dogs/{dogId}/photos/{photoId}``, ``draft: true``) under the dog id it made
itself, before the dog exists. Register makes them the dog's photos (the mark
goes); leaving the wizard deletes them. A wizard the app was killed in, or a
delete that never reached the server, leaves drafts nobody can read (the rules
need the dog) and the AI service never indexes. This deletes every draft older
than ``DRAFT_HOURS``, whether or not a dog came of it: a draft under a dog that
exists is a photo that was removed or failed, never one of its photos.

Idempotent: a photo already gone is simply not found next time. It never logs
ids or names, only counts. Capped per run; a dry run writes nothing.
"""

from __future__ import annotations

import datetime as dt
from collections.abc import Callable
from dataclasses import dataclass
from typing import Any

try:  # the real one when the Admin SDK is installed
    from google.cloud.firestore_v1 import FieldFilter
except ImportError:  # tests: same attributes, nothing else needed

    @dataclass(frozen=True)
    class FieldFilter:  # type: ignore[no-redef]
        field_path: str
        op_string: str
        value: Any


# A day, as ADR-0045 promises: longer than anyone keeps a wizard open.
DRAFT_HOURS = 24
# Per run (reads count against the free plan's 50,000 a day); also one batch.
MAX_DRAFTS = 400


@dataclass
class DraftsRun:
    dry_run: bool
    deleted: int = 0
    young: int = 0  # drafts of a wizard that may still be open
    more_remain: bool = False

    def summary(self) -> str:
        mode = "DRY RUN, nothing written" if self.dry_run else "live"
        verb = "would delete" if self.dry_run else "deleted"
        tail = "; more remain for the next run" if self.more_remain else ""
        return (
            f"draft photos ({mode}): {verb} {self.deleted} older than "
            f"{DRAFT_HOURS} h, kept {self.young} younger{tail}"
        )


def draft_photos(
    db: Any,
    *,
    now: dt.datetime | None = None,
    dry_run: bool = True,
    log: Callable[[str], None] = print,
) -> DraftsRun:
    now = now or dt.datetime.now(dt.timezone.utc)
    cutoff = now - dt.timedelta(hours=DRAFT_HOURS)
    run = DraftsRun(dry_run=dry_run)
    try:
        found = list(
            db.collection_group("photos")
            .where(filter=FieldFilter("draft", "==", True))
            # Projected: a draft holds up to 900 KB of picture.
            .select(["draft", "createdAt"])
            .limit(MAX_DRAFTS + 1)
            .stream()
        )
        run.more_remain = len(found) > MAX_DRAFTS
        old = []
        for snap in found[:MAX_DRAFTS]:
            data = snap.to_dict() or {}
            # Belt and braces: never trust the query alone.
            if data.get("draft") is not True:
                continue
            created = data.get("createdAt")
            # The rules make every draft carry createdAt; one without is no
            # wizard's and goes too.
            if isinstance(created, dt.datetime) and created > cutoff:
                run.young += 1
                continue
            old.append(snap.reference)
        run.deleted = len(old)
        if old and not dry_run:
            batch = db.batch()
            for ref in old:
                batch.delete(ref)
            batch.commit()
    finally:
        log(run.summary())  # also what a run that failed midway had done
    return run
