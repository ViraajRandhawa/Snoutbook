"""What a deleted account leaves behind (ADR-0043). Runs in ``snoutbook_upkeep.py``
after the scan confirmations.

1. Photos: a dog with ``registeredBy == ''`` lost its registrant to an account
   deletion. Its photos' ``uploadedBy`` is set to ``''`` (the app does it too, but
   best effort, and older builds don't). Then the dog gets ``photosUnlinked: true``:
   nobody can add a photo to it any more, so it needs no second look. A dog marked
   ``deleted`` is held by an open report and is left alone.
2. Reports made ``REPORT_DAYS`` ago or earlier are deleted, open or not: the privacy
   policy keeps them no longer than a year. The fallback for the TTL policy, which
   Firestore refuses while the project has billing disabled.
3. A report settled (``handledAt``) more than ``SETTLED_GRACE`` ago loses the ids of
   accounts that are gone, and the copied text if its author is. An open report
   keeps everything, so deleting an account is no way out of one. "Gone" means no
   ``users/{uid}`` document: the app deletes it with the account, and the service
   account cannot ask Firebase Auth.
4. Push tokens (``pushTokens/{uid}``, ADR-0044) of an account that is gone and
   that nobody has touched for ``SETTLED_GRACE``: the app deletes them with the
   account, but a deletion can fail midway. The grace keeps a new account whose
   ``users`` document isn't written yet. Its scan days need nothing here: the
   nightly recount deletes every scan day after a week.

Every write is idempotent, so a run that stopped midway is finished by the next
one, and two at once do no harm: step 3 writes only if the report is unchanged
since it was read (it may have been re-opened). It never logs names, uids or text:
only counts. Each step has a cap per run; a dry run writes nothing.
"""

from __future__ import annotations

import datetime as dt
from collections.abc import Callable
from dataclasses import dataclass
from typing import Any

try:  # the real ones when the Admin SDK is installed
    from google.api_core.exceptions import FailedPrecondition, NotFound
    from google.cloud.firestore_v1 import DELETE_FIELD, FieldFilter
except ImportError:  # tests: same attributes, nothing else needed

    @dataclass(frozen=True)
    class FieldFilter:  # type: ignore[no-redef]
        field_path: str
        op_string: str
        value: Any

    class FailedPrecondition(Exception):  # type: ignore[no-redef]
        pass

    class NotFound(Exception):  # type: ignore[no-redef]
        pass

    DELETE_FIELD = object()  # type: ignore[assignment]

# The app's expireAt is 358 days after the report; a year less a margin for this job.
REPORT_DAYS = 358
# Time to undo a handledAt set by mistake.
SETTLED_GRACE = dt.timedelta(days=1)
# Per run. Reads are capped too (the free plan has 50,000 a day).
MAX_PHOTOS = 500
MAX_REPORTS = 400  # deleted; also the size of one batch
MAX_SETTLED = 1000
MAX_DOGS = 5000
MAX_TOKEN_CHECKS = 2000  # one per person with pushes; read with their users doc


@dataclass
class LeftoversRun:
    dry_run: bool
    dogs: int = 0
    photos_cleared: int = 0
    reports_deleted: int = 0
    open_deleted: int = 0  # of those, never settled
    reports_cleared: int = 0
    push_tokens_deleted: int = 0
    skipped: int = 0  # changed or gone between read and write
    more_remain: bool = False

    def summary(self) -> str:
        mode = "DRY RUN, nothing written" if self.dry_run else "live"
        verb = "would" if self.dry_run else "did"
        tail = "; more remain for the next run" if self.more_remain else ""
        return (
            f"account leftovers ({mode}): {verb} unlink {self.photos_cleared} photos of "
            f"{self.dogs} dogs, {verb} delete {self.reports_deleted} reports older than "
            f"{REPORT_DAYS} days ({self.open_deleted} never settled), {verb} clear "
            f"{self.reports_cleared} settled reports, {verb} delete "
            f"{self.push_tokens_deleted} gone accounts' push tokens, "
            f"{self.skipped} changed meanwhile{tail}"
        )


def _unlink_photos(db: Any, run: LeftoversRun, max_photos: int) -> None:
    dogs = list(
        db.collection("dogs")
        .where(filter=FieldFilter("registeredBy", "==", ""))
        .select(["registeredBy", "status", "photosUnlinked"])
        .limit(MAX_DOGS + 1)
        .stream()
    )
    run.more_remain = run.more_remain or len(dogs) > MAX_DOGS
    for dog in dogs[:MAX_DOGS]:
        data = dog.to_dict() or {}
        # Belt and braces: never trust the query alone.
        if data.get("registeredBy") != "" or data.get("status") == "deleted":
            continue
        if data.get("photosUnlinked") is True:
            continue
        run.dogs += 1
        # Projected: a photo document may hold 900 KB of picture.
        for photo in dog.reference.collection("photos").select(["uploadedBy"]).stream():
            if not (photo.to_dict() or {}).get("uploadedBy"):
                continue
            if not run.dry_run:
                if run.photos_cleared >= max_photos:
                    run.more_remain = True
                    return
                try:
                    photo.reference.update({"uploadedBy": ""})
                except NotFound:
                    run.skipped += 1
                    continue
            run.photos_cleared += 1
        if not run.dry_run:
            try:
                dog.reference.update({"photosUnlinked": True})
            except NotFound:
                run.skipped += 1


def _delete_old_reports(db: Any, run: LeftoversRun, now: dt.datetime) -> None:
    cutoff = now - dt.timedelta(days=REPORT_DAYS)
    found = list(
        db.collection("reports")
        .where(filter=FieldFilter("createdAt", "<=", cutoff))
        .select(["createdAt", "handledAt"])
        .limit(MAX_REPORTS + 1)
        .stream()
    )
    run.more_remain = run.more_remain or len(found) > MAX_REPORTS
    batch = db.batch()
    for snap in found[:MAX_REPORTS]:
        data = snap.to_dict() or {}
        created = data.get("createdAt")
        if not (isinstance(created, dt.datetime) and created <= cutoff):
            continue
        run.reports_deleted += 1
        run.open_deleted += "handledAt" not in data
        batch.delete(snap.reference)
    if run.reports_deleted and not run.dry_run:
        batch.commit()


def _clear_settled_reports(db: Any, run: LeftoversRun, now: dt.datetime) -> None:
    settled = list(
        db.collection("reports")
        .where(filter=FieldFilter("handledAt", "<=", now - SETTLED_GRACE))
        .select(["handledAt", "createdAt", "reporterId", "authorId"])
        .limit(MAX_SETTLED + 1)
        .stream()
    )
    run.more_remain = run.more_remain or len(settled) > MAX_SETTLED
    gone: dict[str, bool] = {}

    def is_gone(uid: Any) -> bool:
        if not isinstance(uid, str) or not uid:
            return False
        if uid not in gone:
            gone[uid] = not db.collection("users").document(uid).get().exists
        return gone[uid]

    for snap in settled[:MAX_SETTLED]:
        data = snap.to_dict() or {}
        handled, created = data.get("handledAt"), data.get("createdAt")
        if not (isinstance(handled, dt.datetime) and handled <= now - SETTLED_GRACE):
            continue
        if isinstance(created, dt.datetime) and created <= now - dt.timedelta(days=REPORT_DAYS):
            continue  # step 2 deletes it
        change: dict[str, Any] = {}
        if is_gone(data.get("reporterId")):
            change["reporterId"] = ""
        if is_gone(data.get("authorId")):
            change.update(authorId=DELETE_FIELD, bodySnapshot="")
        if not change:
            continue
        if not run.dry_run:
            option = db.write_option(last_update_time=snap.update_time)
            try:
                snap.reference.update(change, option=option)
            except (FailedPrecondition, NotFound):
                run.skipped += 1
                continue
        run.reports_cleared += 1


def _drop_gone_push_tokens(db: Any, run: LeftoversRun, now: dt.datetime) -> None:
    docs = list(
        db.collection("pushTokens").select(["updatedAt"]).limit(MAX_TOKEN_CHECKS + 1).stream()
    )
    run.more_remain = run.more_remain or len(docs) > MAX_TOKEN_CHECKS
    gone = []
    for snap in docs[:MAX_TOKEN_CHECKS]:
        at = (snap.to_dict() or {}).get("updatedAt")
        if isinstance(at, dt.datetime) and now - at < SETTLED_GRACE:
            continue
        if not db.collection("users").document(snap.id).get().exists:
            gone.append(snap.reference)
    run.push_tokens_deleted += len(gone)
    if run.dry_run:
        return
    for start in range(0, len(gone), MAX_REPORTS):
        batch = db.batch()
        for ref in gone[start : start + MAX_REPORTS]:
            batch.delete(ref)
        batch.commit()


def account_leftovers(
    db: Any,
    *,
    now: dt.datetime | None = None,
    dry_run: bool = True,
    max_photos: int = MAX_PHOTOS,
    log: Callable[[str], None] = print,
) -> LeftoversRun:
    now = now or dt.datetime.now(dt.timezone.utc)
    run = LeftoversRun(dry_run=dry_run)
    try:
        _delete_old_reports(db, run, now)
        _clear_settled_reports(db, run, now)
        _unlink_photos(db, run, max_photos)
        _drop_gone_push_tokens(db, run, now)
    finally:
        log(run.summary())  # also what a run that failed midway had done
    return run
