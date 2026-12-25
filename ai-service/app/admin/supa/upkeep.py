"""Upkeep on Supabase, run on berry in place of the Modal jobs (ADR-0049).

pg_cron already does what needs only SQL (``supabase/migrations/..._jobs.sql``:
expired receipts and answers, the daily sweep). What is left needs the outside:

- ``alerts``: email reports@ about new reports (F-016, act within 24 h), then the
  owner about new signups; through Resend, as on Modal. Ids, reasons and times
  only, never names or emails (privacy policy).
- ``purge``: erase dogs that an open report held back once nothing holds them
  (ADR-0030), photos included.
- ``drafts``: photos uploaded but never attached to a registered dog, after
  24 h (ADR-0045), held ones too; filter vouchers for heroes older than 2 days;
  avatars no profile shows and no open report holds (``avatars``).
- ``holds``: bytes of photos held after upload (reports, a reviewer) leave the
  public bucket (ADR-0052, ``photo_review sweep``), and so do deleted dogs' photos and
  avatars reports took down (``sweep_gone``). Always live: it hides, never deletes.

``python -m app.admin.supa.upkeep alerts|purge|drafts|holds|all``. Deletes only with
``UPKEEP_LIVE=true``; otherwise it says what it would do.
"""

from __future__ import annotations

import datetime as dt
import logging
import sys
from collections import Counter
from collections.abc import Callable
from typing import Any

from app.admin.supa.db import Db, read_secret
from app.admin.supa.eraser import erase_dog
from app.admin.supa.storage import AVATAR_BUCKET, BUCKET, HELD_BUCKET, Storage

logger = logging.getLogger(__name__)
IST = dt.timezone(dt.timedelta(hours=5, minutes=30))
LOOKBACK = dt.timedelta(days=3)
MAX_PER_EMAIL = 200
MAX_SIGNUPS = 500
# The shortest time between two notices of a kind. They go through the same Resend plan
# as sign-up confirmations (100 emails a UTC day) and the job runs every half hour: this
# makes at most about 20 a day. The first after a quiet time still goes at once.
REPORTS_GAP = dt.timedelta(hours=2)  # each one is to be handled within 24 h
SIGNUPS_GAP = dt.timedelta(hours=4)
FLOOD_FROM_ONE = 5
MAX_PURGE = 50
MAX_DRAFTS = 400
DRAFT_HOURS = 24
RESEND_URL = "https://api.resend.com/emails"
METHODS = {"google": "Google", "apple": "Apple", "email": "email and password"}

Send = Callable[[str, str, str], None]  # (subject, text, idempotency key)


def _at(t: dt.datetime) -> str:
    return t.astimezone(IST).strftime("%d %b %H:%M IST")


def compose_reports(rows: list[tuple[Any, ...]], project: str) -> tuple[str, str]:
    """rows: (id, created_at, reason, target_type, dog_id, comment_id, reporter_id)."""
    reasons = Counter(r[2] for r in rows)
    what = ", ".join(f"{n} {r}" if n > 1 else r for r, n in reasons.most_common())
    n = len(rows)
    s = "s" if n > 1 else ""
    lines = [
        f"{n} new report{s} in {project}. Act within 24 h of each one (App Store guideline 1.2).",
        "",
    ]
    for rid, at, reason, target, dog, comment, _ in rows:
        ids = f"dog {dog}" + (f", comment {comment}" if target == "comment" else "")
        lines.append(f"- {_at(at)}: {reason}, on a {target} ({ids}), report {rid}")
    top = Counter(r[6] for r in rows if r[6]).most_common(1)
    if top and top[0][1] >= FLOOD_FROM_ONE:
        lines += [
            "",
            f"{top[0][1]} of these came from one account: likely report spam. Compare "
            "reporter_id in the reports table and block it if so.",
        ]
    lines += [
        "",
        "Set handled_at on the report once dealt with; an open report holds its dog or "
        "comment back from deletion (ADR-0030).",
    ]
    return f"Snoutbook: {n} new report{s} ({what})", "\n".join(lines)


def compose_signups(rows: list[tuple[Any, ...]], total: int) -> tuple[str, str]:
    """rows: (created_at, provider, has a dog). When and how, nothing that says who."""
    n = len(rows)
    lines = []
    for at, provider, has_dog in rows:
        how = METHODS.get(provider or "")
        parts = [
            "someone",
            *([f"signed in with {how}"] if how else []),
            "has added a dog" if has_dog else "no dog added yet",
        ]
        lines.append(f"- {_at(at)}: {', '.join(parts)}")
    lines += ["", f"Users in total: {total}"]
    return ("New Snoutbook signup" if n == 1 else f"{n} new Snoutbook signups"), "\n".join(lines)


def _may_send(db: Db, kind: str, gap: dt.timedelta, now: dt.datetime) -> bool:
    last = db.one("select at from upkeep_state where key = %s", (f"{kind}_mail",))
    return last is None or now - last >= gap


def _sent(db: Db, kind: str, now: dt.datetime) -> None:
    db.one(
        "insert into upkeep_state (key, at) values (%s, %s)"
        " on conflict (key) do update set at = excluded.at",
        (f"{kind}_mail", now),
    )


def send_reports(db: Db, send: Send, project: str, *, now: dt.datetime) -> int:
    if not _may_send(db, "reports", REPORTS_GAP, now):
        return 0
    rows = db.all(
        "select r.id, r.created_at, r.reason, r.target_type, r.dog_id, r.comment_id,"
        " r.reporter_id::text"
        " from reports r where r.created_at > %s and r.handled_at is null"
        " and not exists (select 1 from report_alerts a where a.report_id = r.id)"
        " order by r.created_at, r.id limit %s",
        (now - LOOKBACK, MAX_PER_EMAIL),
    )
    if not rows:
        return 0
    subject, text = compose_reports(rows, project)
    send(subject, text, "reports-" + "-".join(sorted(r[0] for r in rows))[:200])
    # After the send: a failed write sends the same email again, never misses one.
    db.one(
        "insert into report_alerts (report_id) select unnest(%s::text[]) on conflict do nothing",
        ([r[0] for r in rows],),
    )
    _sent(db, "reports", now)
    return len(rows)


def send_signups(db: Db, send: Send, *, now: dt.datetime) -> int:
    since = db.one("select at from upkeep_state where key = 'signups'")
    if since is None:  # first run: start from now, mail no backlog
        db.one("insert into upkeep_state (key, at) values ('signups', %s)", (now,))
        return 0
    if not _may_send(db, "signups", SIGNUPS_GAP, now):
        return 0
    rows = db.all(
        "select p.created_at, u.raw_app_meta_data->>'provider',"
        " exists (select 1 from dogs d where d.registered_by = p.id)"
        " from profiles p join auth.users u on u.id = p.id where p.created_at > %s"
        " order by p.created_at limit %s",
        (since, MAX_SIGNUPS),
    )
    if not rows:
        return 0
    total = db.one("select count(*) from profiles")
    subject, text = compose_signups(rows, int(total))
    last = rows[-1][0]
    send(subject, text, f"signups-{last.isoformat()}")
    db.one("update upkeep_state set at = %s where key = 'signups'", (last,))
    _sent(db, "signups", now)
    return len(rows)


def purge(db: Db, storage: Storage, *, live: bool) -> int:
    """Deleted dogs nothing holds any more: no open report on the dog or its comments."""
    ids = [
        r[0]
        for r in db.all(
            "select d.id from dogs d where d.status = 'deleted' and not exists"
            " (select 1 from reports r where r.dog_id = d.id and r.handled_at is null)"
            " order by d.deleted_at nulls first limit %s",
            (MAX_PURGE,),
        )
    ]
    for dog_id in ids:
        outcome = erase_dog(db, dog_id, dry_run=not live)
        if live and not outcome.held_by_dog_report:
            storage.remove_dog(dog_id)
        logger.info(outcome.line(dry_run=not live))
    return len(ids)


def drafts(db: Db, storage: Storage, *, live: bool) -> int:
    rows = db.all(
        "select o.bucket_id, o.name from storage.objects o"
        " where o.bucket_id in (%s, %s)"
        " and o.created_at < now() - make_interval(hours => %s)"
        " and not exists (select 1 from dog_photos p where p.storage_path = o.name)"
        " and o.name not like 'avatars/%%'"
        " order by o.created_at limit %s",
        (BUCKET, HELD_BUCKET, DRAFT_HOURS, MAX_DRAFTS),
    )
    names = [r[1] for r in rows]
    if live:
        for bucket in (BUCKET, HELD_BUCKET):
            storage.remove([n for b, n in rows if b == bucket], bucket=bucket)
        if db.one("select to_regclass('public.image_checks') is not null"):
            db.one("delete from image_checks where created_at < now() - interval '2 days'")
    logger.info(
        "drafts: %s %d unattached photo(s)", "removed" if live else "would remove", len(names)
    )
    avatars(db, storage, live=live)
    return len(names)


def avatars(db: Db, storage: Storage, *, live: bool) -> int:
    """Avatars nobody shows (M40): replaced or removed ones the upload route missed, a
    deleted account's, and held ones whose reports are all handled."""
    public = db.all(
        "select o.name from storage.objects o where o.bucket_id = %s"
        " and o.created_at < now() - make_interval(hours => %s)"
        " and not exists (select 1 from profiles p where p.avatar_path = o.name)"
        " and not exists (select 1 from reports r where r.target_type = 'avatar'"
        " and r.body_snapshot = o.name and r.handled_at is null)"
        " order by o.created_at limit %s",
        (AVATAR_BUCKET, DRAFT_HOURS, MAX_DRAFTS),
    )
    held = db.all(
        "select o.name from storage.objects o where o.bucket_id = %s and o.name like 'avatars/%%'"
        " and not exists (select 1 from reports r where r.target_type = 'avatar'"
        " and 'avatars/' || r.body_snapshot = o.name and r.handled_at is null)"
        " order by o.created_at limit %s",
        (HELD_BUCKET, MAX_DRAFTS),
    )
    if live:
        storage.remove([r[0] for r in public], bucket=AVATAR_BUCKET)
        storage.remove([r[0] for r in held], bucket=HELD_BUCKET)
    logger.info(
        "avatars: %s %d unused, %d no longer held",
        "removed" if live else "would remove",
        len(public),
        len(held),
    )
    return len(public) + len(held)


def resend_sender(api_key: str, mail_from: str, to: str, *, client: Any = None) -> Send:  # noqa: ANN401
    if not (api_key and mail_from and to):
        raise ValueError("Resend key file, MAIL_FROM and the recipient must all be set")
    import httpx

    http = client or httpx.Client(timeout=20.0)

    def send(subject: str, text: str, key: str) -> None:
        r = http.post(
            RESEND_URL,
            json={"from": mail_from, "to": [to], "subject": subject, "text": text},
            headers={"Authorization": f"Bearer {api_key}", "Idempotency-Key": key},
        )
        if r.status_code >= 300:  # the body says why; the key never prints
            raise RuntimeError(f"Resend {r.status_code}: {r.text[:300]!r}")

    return send


def main(argv: list[str]) -> int:
    from app.admin.supa import shared
    from app.config import get_settings

    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s")
    s = get_settings()
    job = argv[0] if argv else "all"
    if job not in ("alerts", "purge", "drafts", "holds", "pushes", "all"):
        print(__doc__)
        return 2
    db, storage = shared(s)
    now = dt.datetime.now(dt.UTC)
    failed = False

    def step(name: str, run: Callable[[], object]) -> None:
        """One job of the run: when it fails the run says so, and the next ones still go."""
        nonlocal failed
        try:
            run()
        except Exception:
            logger.exception("%s: failed", name)
            failed = True

    def reports() -> None:
        key = read_secret(s.resend_key_file, "RESEND_KEY_FILE")
        project = s.supabase_url.removeprefix("https://").split(".")[0]
        n = send_reports(db, resend_sender(key, s.mail_from, s.reports_to), project, now=now)
        logger.info("reports: %d sent", n)

    def signups() -> None:
        key = read_secret(s.resend_key_file, "RESEND_KEY_FILE")
        to = s.signups_to or s.reports_to
        n = send_signups(db, resend_sender(key, s.mail_from, to), now=now)
        logger.info("signups: %d sent", n)

    def purges() -> None:
        logger.info("purge: %d dog(s)", purge(db, storage, live=s.upkeep_live))

    def holds() -> None:
        if not db.one("select to_regclass('public.photo_holds') is not null"):
            return
        from app.admin.supa.photo_review import sweep, sweep_gone

        logger.info("holds: %d moved to the private bucket", sweep(db, storage))
        logger.info(
            "holds: %d deleted dogs' photo(s), %d held avatar(s) moved to the private bucket",
            *sweep_gone(db, storage),
        )

    def pushes() -> None:
        if not (s.push_enabled and db.one("select to_regclass('public.push_queue') is not null")):
            return
        from app.admin.supa.push import ApnsSender, drain_queue

        sender = ApnsSender.from_settings(s)
        if sender is not None:
            logger.info("pushes: %d sent", drain_queue(db, sender))

    if job in ("alerts", "all"):
        step("reports", reports)
        step("signups", signups)
    if job in ("purge", "all"):
        step("purge", purges)
    if job in ("drafts", "all"):
        step("drafts", lambda: drafts(db, storage, live=s.upkeep_live))
    if job in ("holds", "all"):
        step("holds", holds)
    if job in ("pushes", "all"):
        step("pushes", pushes)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
