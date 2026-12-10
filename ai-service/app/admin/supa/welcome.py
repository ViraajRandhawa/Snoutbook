"""The welcome email: sends what the database queued (``welcome_emails``).

A trigger on ``auth.users`` queues an account once its address is confirmed
(migration ``..._welcome_emails.sql``). With ``WELCOME_EMAILS=true`` the service
looks at the queue every minute and sends through Resend, within
``WELCOME_PER_HOUR`` and ``WELCOME_PER_DAY``. A failed send is tried again with a
doubling wait, ``MAX_ATTEMPTS`` times in all. Resend's idempotency key is the
user, so a crash between sending and recording does not send twice.

    python -m app.admin.supa.welcome status
    python -m app.admin.supa.welcome backfill          # counts only
    python -m app.admin.supa.welcome backfill --send   # queue every account without one
    python -m app.admin.supa.welcome drain             # send what is due, now
    python -m app.admin.supa.welcome preview ADDRESS   # one sample, records nothing

Logs name accounts by id, never by address.
"""

from __future__ import annotations

import logging
import sys
import threading
import time
from collections.abc import Callable
from typing import Any

from app.admin.supa.db import Db, read_secret
from app.mail import layout
from app.mail.messages import welcome

logger = logging.getLogger(__name__)
RESEND_URL = "https://api.resend.com/emails"
FROM = "Snoutbook <no-reply@snoutbook.in>"  # the address Auth's SMTP sends from
MAX_ATTEMPTS = 8  # waits of 2, 4 ... 128 min: inside Resend's 24 h key window
BATCH = 10
POLL_SECONDS = 60.0
GAP_SECONDS = 0.6  # Resend allows a few requests a second


class RateLimited(RuntimeError):
    """Resend said wait: stop the round, and do not count the attempt."""


class Rejected(RuntimeError):
    """Resend will never take this one."""


Send = Callable[[str, str], None]  # (address, idempotency key)


def resend_welcome(api_key: str, *, client: Any = None) -> Send:  # noqa: ANN401
    import httpx

    http = client or httpx.Client(timeout=20.0)

    def send(to: str, key: str) -> None:
        mail = welcome(to)
        r = http.post(
            RESEND_URL,
            json={
                "from": FROM,
                "to": [to],
                "reply_to": layout.SUPPORT,
                "subject": mail.subject,
                "html": layout.html(mail),
                "text": layout.text(mail),
            },
            headers={"Authorization": f"Bearer {api_key}", "Idempotency-Key": key},
        )
        if r.status_code < 300:
            return
        # This key was already accepted with an older wording: it has been sent.
        if r.status_code == 409 and "invalid_idempotent_request" in r.text:
            return
        why = f"Resend {r.status_code}: {r.text[:200]}".replace(to, "<address>")
        if r.status_code == 429:
            raise RateLimited(why)
        if r.status_code == 422:
            raise Rejected(why)
        raise RuntimeError(why)

    return send


def room(db: Db, *, per_hour: int, per_day: int) -> int:
    """How many more may go out now."""
    hour, day = db.all(
        "select count(*) filter (where sent_at > now() - interval '1 hour'), count(*)"
        " from welcome_emails where sent_at > now() - interval '1 day'"
    )[0]
    return max(0, min(per_hour - hour, per_day - day))


def claim(db: Db) -> tuple[str, str | None] | None:
    """Take the oldest due row: count the attempt and push its next try out, so
    nothing else picks it up meanwhile. (user id, address or None if no longer due.)"""
    rows = db.all(
        "update welcome_emails w set attempts = w.attempts + 1,"
        " next_try_at = now() + make_interval(mins => (2 ^ (w.attempts + 1))::int)"
        " where w.user_id = (select q.user_id from welcome_emails q where q.sent_at is null"
        "  and q.attempts < %s and q.next_try_at <= now()"
        "  order by q.queued_at limit 1 for update skip locked)"
        " returning w.user_id::text, (select u.email from auth.users u"
        "  where u.id = w.user_id and welcome_eligible(u))",
        (MAX_ATTEMPTS,),
    )
    return (rows[0][0], rows[0][1]) if rows else None


def drain(
    db: Db,
    send: Send,
    *,
    per_hour: int,
    per_day: int,
    sleep: Callable[[float], object] = time.sleep,
) -> int:
    """Send what is due, as far as the limits allow. Returns how many went."""
    sent = 0
    for _ in range(min(BATCH, room(db, per_hour=per_hour, per_day=per_day))):
        row = claim(db)
        if row is None:
            break
        uid, to = row
        if not to:  # address gone since it was queued
            db.one("delete from welcome_emails where user_id = %s and sent_at is null", (uid,))
            continue
        try:
            send(to, f"welcome-{uid}")
        except RateLimited as e:
            db.one(
                "update welcome_emails set attempts = attempts - 1, last_error = %s,"
                " next_try_at = now() + interval '1 hour' where user_id = %s",
                (str(e), uid),
            )
            logger.warning("welcome: rate limited, waiting")
            break
        except Exception as e:
            final = isinstance(e, Rejected)
            db.one(
                "update welcome_emails set last_error = %s,"
                " attempts = case when %s then %s else attempts end where user_id = %s",
                (f"{type(e).__name__}: {e}"[:300], final, MAX_ATTEMPTS, uid),
            )
            logger.warning("welcome: not sent to user %s (%s)", uid, type(e).__name__)
        else:
            db.one(
                "update welcome_emails set sent_at = now(), last_error = null where user_id = %s",
                (uid,),
            )
            sent += 1
            sleep(GAP_SECONDS)
    return sent


_MISSING = (
    " from auth.users u where welcome_eligible(u)"
    " and (u.banned_until is null or u.banned_until < now())"
    " and not exists (select 1 from welcome_emails w where w.user_id = u.id)"
)


def backfill(db: Db, *, queue: bool) -> int:
    """Accounts with a confirmed address and no welcome row; ``queue`` adds one each."""
    if not queue:
        return int(db.one("select count(*)" + _MISSING))
    return len(
        db.all(
            "insert into welcome_emails (user_id) select u.id"
            + _MISSING
            + " on conflict do nothing returning user_id"
        )
    )


def status(db: Db) -> str:
    sent, waiting, gave_up = db.all(
        "select count(*) filter (where sent_at is not null),"
        " count(*) filter (where sent_at is null and attempts < %s),"
        " count(*) filter (where sent_at is null and attempts >= %s) from welcome_emails",
        (MAX_ATTEMPTS, MAX_ATTEMPTS),
    )[0]
    return f"sent {sent}, waiting {waiting}, gave up {gave_up}"


class Worker:
    """The service's thread that empties the queue."""

    def __init__(self, db: Db, send: Send, *, per_hour: int, per_day: int) -> None:
        self._db, self._send = db, send
        self._limits = {"per_hour": per_hour, "per_day": per_day}
        self._stop = threading.Event()
        self._thread = threading.Thread(target=self._run, name="welcome", daemon=True)

    def start(self) -> None:
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()
        self._thread.join(timeout=5)

    def _run(self) -> None:
        while not self._stop.wait(POLL_SECONDS):
            try:
                n = drain(self._db, self._send, sleep=self._stop.wait, **self._limits)
                if n:
                    logger.info("welcome: %d sent", n)
            except Exception:
                logger.exception("welcome: round failed")


def from_settings(settings: Any, db: Db) -> Worker:  # noqa: ANN401
    key = read_secret(settings.resend_key_file, "RESEND_KEY_FILE")
    return Worker(
        db,
        resend_welcome(key),
        per_hour=settings.welcome_per_hour,
        per_day=settings.welcome_per_day,
    )


def main(argv: list[str]) -> int:
    from app.admin.supa import shared
    from app.config import get_settings

    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s")
    job, rest = (argv[0], argv[1:]) if argv else ("", [])
    ok = (
        (job in ("status", "drain") and not rest)
        or (job == "backfill" and rest in ([], ["--send"]))
        or (job == "preview" and len(rest) == 1 and "@" in rest[0])
    )
    if not ok:
        print(__doc__)
        return 2
    s = get_settings()
    if job == "preview":
        key = read_secret(s.resend_key_file, "RESEND_KEY_FILE")
        resend_welcome(key)(rest[0], f"welcome-preview-{int(time.time())}")
        print("preview sent")
        return 0
    db, _ = shared(s)
    if job == "backfill":
        if not rest:
            print(f"{backfill(db, queue=False)} account(s) would be queued. Add --send to do it.")
            return 0
        print(f"queued {backfill(db, queue=True)} account(s)")
        if not s.welcome_emails:
            print("WELCOME_EMAILS is off: run `drain` to send them.")
    elif job == "drain":
        key = read_secret(s.resend_key_file, "RESEND_KEY_FILE")
        send = resend_welcome(key)
        n = drain(db, send, per_hour=s.welcome_per_hour, per_day=s.welcome_per_day)
        print(f"sent {n}")
    print(status(db))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
