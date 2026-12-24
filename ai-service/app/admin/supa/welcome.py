"""The welcome email, the Android waitlist email and the Play test invite: sends
what the database queued (``welcome_emails``, ``waitlist_emails``,
``waitlist_invites``).

A trigger on ``auth.users`` queues an account once its address is confirmed
(migration ``..._welcome_emails.sql``); one on ``android_waitlist`` queues each
address that joins (``..._waitlist_emails.sql``). With ``WELCOME_EMAILS=true``
and ``WAITLIST_EMAILS=true`` the service looks at the queues every minute and
sends through Resend, welcome first, within ``WELCOME_PER_HOUR``. Resend's free
plan takes 100 emails a UTC day, sign-up confirmations included, so ours stop
for the day once everything sent that day reaches ``WELCOME_PER_DAY``; what is
queued goes after the next midnight UTC. A failed send is tried again
with a doubling wait, ``MAX_ATTEMPTS`` times in all. Resend's idempotency key is
the user (welcome) or a hash of the address (waitlist), so a crash between
sending and recording does not send twice.

The invite carries the closed test's opt-in link (``SNOUTBOOK_PLAY_OPTIN_URL``)
and goes only to addresses that went into a CSV for Play's tester list
(``..._waitlist_invites.sql``). Only ``invite-waitlist --send`` queues invites,
run after the CSV is on Play's list: the export marks the addresses, but only a
person knows when the upload is done, and an invite that comes before it leads to
a refusal on Play. With ``PLAY_INVITES=true`` the service sends what is queued,
before the confirmation; an address that got the invite is not sent the
confirmation.

    python -m app.admin.supa.welcome status
    python -m app.admin.supa.welcome backfill          # counts only
    python -m app.admin.supa.welcome backfill --send   # queue every account without one
    python -m app.admin.supa.welcome drain             # send what is due, now (both kinds)
    python -m app.admin.supa.welcome preview ADDRESS   # one sample, records nothing
    python -m app.admin.supa.welcome preview-waitlist ADDRESS
    python -m app.admin.supa.welcome preview-invite ADDRESS
    python -m app.admin.supa.welcome export-waitlist > FILE   # the CSV for Play; count on stderr
    python -m app.admin.supa.welcome invite-waitlist          # counts only
    python -m app.admin.supa.welcome invite-waitlist --send   # invite every exported address

Logs name accounts by id, never by address. Only export-waitlist prints addresses,
and it refuses to print them to a terminal.
"""

from __future__ import annotations

import hashlib
import logging
import sys
import threading
import time
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from typing import Any

from app.admin.supa.db import Db, read_secret
from app.mail import layout
from app.mail.layout import Email
from app.mail.messages import account_deleted, play_invite, waitlist, welcome

logger = logging.getLogger(__name__)
RESEND_URL = "https://api.resend.com/emails"
FROM = "Snoutbook <no-reply@snoutbook.in>"  # the address Auth's SMTP sends from
MAX_ATTEMPTS = 8  # waits of 2, 4 ... 128 min: inside Resend's 24 h key window
BATCH = 10
POLL_SECONDS = 60.0
GAP_SECONDS = 0.6  # Resend allows a few requests a second
# "Your account is deleted" may go this far past WELCOME_PER_DAY: it can't wait for
# days, because the address is dropped after 7.
DELETION_EXTRA = 20


class RateLimited(RuntimeError):
    """Resend said wait: stop the round, and do not count the attempt."""


class Rejected(RuntimeError):
    """Resend will never take this one."""


# (address, idempotency key) -> emails Resend counts today, when it says so
Send = Callable[[str, str], int | None]


class Day:
    """Emails Resend counted today that the database can't show: a confirmation
    asked for twice, one to an account deleted since, the upkeep's own mail."""

    def __init__(self) -> None:
        self._date, self._unseen = "", 0

    def learn(self, used: int, counted: int) -> None:
        self._date, self._unseen = _utc_date(), max(0, used - counted)

    def unseen(self) -> int:
        return self._unseen if self._date == _utc_date() else 0


def _utc_date() -> str:
    return time.strftime("%Y-%m-%d", time.gmtime())


@dataclass(frozen=True)
class Kind:
    """One queue: its table and key column, the address of queue row ``w`` (SQL,
    null once it should not be sent), the email, and Resend's idempotency key."""

    name: str
    table: str
    key: str
    address: str
    build: Callable[[str], Email]
    idem: Callable[[str, str], str]  # (row key, address)


WELCOME = Kind(
    "welcome",
    "welcome_emails",
    "user_id",
    "(select u.email from auth.users u where u.id = w.user_id and welcome_eligible(u))",
    welcome,
    lambda uid, _: f"welcome-{uid}",
)


def _address_key(prefix: str) -> Callable[[str, str], str]:
    return lambda _, to: prefix + "-" + hashlib.sha256(to.encode()).hexdigest()[:40]


# Keyed by the address, not the row: leaving and joining again within Resend's
# 24 h key window does not send a second email. Not sent once the address has
# had the invite, which says all the confirmation would.
WAITLIST = Kind(
    "waitlist",
    "waitlist_emails",
    "waitlist_id",
    "(select a.email from android_waitlist a where a.id = w.waitlist_id and not exists"
    " (select 1 from waitlist_invites i where i.waitlist_id = a.id and i.sent_at is not null))",
    waitlist,
    _address_key("waitlist"),
)
OPTIN_PREFIX = "https://play.google.com/apps/testing/"


def optin_url(url: str) -> str:
    """The opt-in link as Play Console shows it, or ValueError: it goes to every address."""
    url = url.strip()
    if (
        not url.startswith(OPTIN_PREFIX)
        or len(url) == len(OPTIN_PREFIX)
        or any(c in url for c in "?#\"'<> ")
    ):
        raise ValueError(f"SNOUTBOOK_PLAY_OPTIN_URL must be {OPTIN_PREFIX}<package>")
    return url


def play_invite_kind(url: str) -> Kind:
    """The Play test invite, with the test's opt-in link."""
    link = optin_url(url)
    return Kind(
        "invite",
        "waitlist_invites",
        "waitlist_id",
        "(select a.email from android_waitlist a where a.id = w.waitlist_id)",
        lambda to: play_invite(to, link),
        _address_key("invite"),
    )


DELETION = Kind(
    "deletion",
    "deletion_emails",
    "id",
    "w.email",
    account_deleted,
    _address_key("deleted"),
)

TABLES = ("welcome_emails", "waitlist_emails", "waitlist_invites", "deletion_emails")


def resend_welcome(api_key: str, *, client: Any = None) -> Send:  # noqa: ANN401
    return resend(api_key, welcome, client=client)


def resend(api_key: str, build: Callable[[str], Email], *, client: Any = None) -> Send:  # noqa: ANN401
    import httpx

    http = client or httpx.Client(timeout=20.0)

    def send(to: str, key: str) -> int | None:
        mail = build(to)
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
            used = r.headers.get("x-resend-daily-quota", "")  # free plan only
            return int(used) if used.isdecimal() else None
        # This key was already accepted with an older wording: it has been sent.
        if r.status_code == 409 and "invalid_idempotent_request" in r.text:
            return None
        why = f"Resend {r.status_code}: {r.text[:200]}".replace(to, "<address>")
        if r.status_code == 429:
            raise RateLimited(why)
        if r.status_code == 422:
            raise Rejected(why)
        raise RuntimeError(why)

    return send


# Auth keeps the time of each account's last email of a kind. A changed address
# counts twice: Auth writes to the old one and the new one.
_AUTH_TODAY = (
    "(select coalesce(sum(s.n), 0) from auth.users u cross join lateral (values"
    " (u.confirmation_sent_at, 1), (u.recovery_sent_at, 1), (u.email_change_sent_at, 2)"
    ") s(at, n) where s.at >= date_trunc('day', now(), 'UTC'))"
)


def sent(db: Db) -> tuple[int, int]:
    """(our emails of the last hour, everyone's of this UTC day: ours and Auth's)."""
    ours = " union all ".join(
        f"select sent_at from {t} where sent_at > now() - interval '1 day'" for t in TABLES
    )
    hour, day = db.all(
        "select count(*) filter (where sent_at > now() - interval '1 hour'),"
        f" count(*) filter (where sent_at >= date_trunc('day', now(), 'UTC')) + {_AUTH_TODAY}"
        f" from ({ours}) s"
    )[0]
    return int(hour), int(day)


def claim(db: Db, kind: Kind = WELCOME) -> tuple[str, str | None] | None:
    """Take the oldest due row: count the attempt and push its next try out, so
    nothing else picks it up meanwhile. (row key, address or None if no longer due.)"""
    t, k = kind.table, kind.key
    rows = db.all(
        f"update {t} w set attempts = w.attempts + 1,"
        " next_try_at = now() + make_interval(mins => (2 ^ (w.attempts + 1))::int)"
        f" where w.{k} = (select q.{k} from {t} q where q.sent_at is null"
        "  and q.attempts < %s and q.next_try_at <= now()"
        "  order by q.queued_at limit 1 for update skip locked)"
        f" returning w.{k}::text, {kind.address}",
        (MAX_ATTEMPTS,),
    )
    return (rows[0][0], rows[0][1]) if rows else None


def drain(
    db: Db,
    send: Send,
    *,
    per_hour: int,
    per_day: int,
    kind: Kind = WELCOME,
    sleep: Callable[[float], object] = time.sleep,
    today: Day | None = None,
) -> int:
    """Send what is due, as far as the limits allow. Returns how many went."""
    today = today or Day()
    t, k = kind.table, kind.key
    if kind.name == "deletion":
        # Never keep a deleted user's address past 7 days, whatever its state.
        db.one(
            f"update {t} set email = null"
            " where email is not null and queued_at < now() - interval '7 days'"
        )
    stop = per_day + (DELETION_EXTRA if kind.name == "deletion" else 0)
    hour, day = sent(db)
    gone = 0
    for _ in range(BATCH):
        if hour + gone >= per_hour or day + gone + today.unseen() >= stop:
            break
        row = claim(db, kind)
        if row is None:
            break
        uid, to = row
        if not to:  # address gone since it was queued
            db.one(f"delete from {t} where {k} = %s and sent_at is null", (uid,))
            continue
        try:
            used = send(to, kind.idem(uid, to))
        except RateLimited as e:
            db.one(
                f"update {t} set attempts = attempts - 1, last_error = %s,"
                f" next_try_at = now() + interval '1 hour' where {k} = %s",
                (str(e), uid),
            )
            logger.warning("%s: rate limited, waiting", kind.name)
            break
        except Exception as e:
            final = isinstance(e, Rejected)
            if kind.name == "deletion":
                db.one(
                    f"update {t} set last_error = %s,"
                    " attempts = case when %s then %s else attempts end,"
                    " email = case when %s or attempts >= %s then null else email end"
                    f" where {k} = %s",
                    (
                        f"{type(e).__name__}: {e}"[:300],
                        final,
                        MAX_ATTEMPTS,
                        final,
                        MAX_ATTEMPTS,
                        uid,
                    ),
                )
            else:
                db.one(
                    f"update {t} set last_error = %s,"
                    " attempts = case when %s then %s else attempts end"
                    f" where {k} = %s",
                    (f"{type(e).__name__}: {e}"[:300], final, MAX_ATTEMPTS, uid),
                )
            logger.warning("%s: not sent to row %s (%s)", kind.name, uid, type(e).__name__)
        else:
            if kind.name == "deletion":
                db.one(
                    f"update {t} set sent_at = now(), email = null, last_error = null"
                    f" where {k} = %s",
                    (uid,),
                )
            else:
                db.one(
                    f"update {t} set sent_at = now(), last_error = null where {k} = %s",
                    (uid,),
                )
            gone += 1
            if used is not None:
                today.learn(used, day + gone)
            sleep(GAP_SECONDS)
    return gone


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


def invites(db: Db, *, queue: bool) -> tuple[int, int]:
    """(exported addresses without an invite, addresses not exported yet); ``queue``
    queues the first, due now: run it after the CSV is on Play's tester list."""
    if queue:
        n = int(db.one("select queue_waitlist_invites(interval '0')"))
    else:
        n = int(
            db.one(
                "select count(*) from android_waitlist a where a.exported_at is not null"
                " and not exists (select 1 from waitlist_invites i where i.waitlist_id = a.id)"
            )
        )
    return n, int(db.one("select count(*) from android_waitlist where exported_at is null"))


def export(db: Db, out: Any) -> int:  # noqa: ANN401 — a text file
    """Write every waitlist address to ``out``, one a line, for Play's tester list."""
    rows = db.all("select export_android_waitlist()")
    out.writelines(f"{r[0]}\n" for r in rows)
    return len(rows)


def status(db: Db, kind: Kind = WELCOME) -> str:
    sent, waiting, gave_up = db.all(
        "select count(*) filter (where sent_at is not null),"
        " count(*) filter (where sent_at is null and attempts < %s),"
        f" count(*) filter (where sent_at is null and attempts >= %s) from {kind.table}",
        (MAX_ATTEMPTS, MAX_ATTEMPTS),
    )[0]
    return f"{kind.name}: sent {sent}, waiting {waiting}, gave up {gave_up}"


class Worker:
    """The service's thread that empties the queues, in order (welcome first)."""

    def __init__(
        self,
        db: Db,
        jobs: Sequence[tuple[Kind, Send]],
        *,
        per_hour: int,
        per_day: int,
    ) -> None:
        self._db, self._jobs = db, list(jobs)
        self._limits = {"per_hour": per_hour, "per_day": per_day}
        self._today = Day()
        self._stop = threading.Event()
        self._thread = threading.Thread(target=self._run, name="welcome", daemon=True)

    def start(self) -> None:
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()
        self._thread.join(timeout=5)

    def _run(self) -> None:
        while not self._stop.wait(POLL_SECONDS):
            self.round()

    def round(self) -> None:
        for kind, send in self._jobs:
            try:
                n = drain(
                    self._db,
                    send,
                    kind=kind,
                    sleep=self._stop.wait,
                    today=self._today,
                    **self._limits,
                )
                if n:
                    logger.info("%s: %d sent", kind.name, n)
            except Exception:
                logger.exception("%s: round failed", kind.name)


def from_settings(settings: Any, db: Db) -> Worker:  # noqa: ANN401
    key = read_secret(settings.resend_key_file, "RESEND_KEY_FILE")
    invite = None
    if settings.play_invites:
        try:
            invite = play_invite_kind(settings.snoutbook_play_optin_url)
        except ValueError as e:
            logger.error("invite: not started: %s", e)  # the other kinds still go
    # The invite before the confirmation, so a new address gets only the invite.
    flags = (
        (DELETION, True),
        (WELCOME, settings.welcome_emails),
        (invite, invite is not None),
        (WAITLIST, settings.waitlist_emails),
    )
    return Worker(
        db,
        [(k, resend(key, k.build)) for k, on in flags if on and k is not None],
        per_hour=settings.welcome_per_hour,
        per_day=settings.welcome_per_day,
    )


def main(argv: list[str]) -> int:
    from app.admin.supa import shared
    from app.config import get_settings

    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s")
    job, rest = (argv[0], argv[1:]) if argv else ("", [])
    ok = (
        (job in ("status", "drain", "export-waitlist") and not rest)
        or (job in ("backfill", "invite-waitlist") and rest in ([], ["--send"]))
        or (
            job in ("preview", "preview-waitlist", "preview-invite")
            and len(rest) == 1
            and "@" in rest[0]
        )
    )
    if not ok:
        print(__doc__)
        return 2
    s = get_settings()
    invite = None
    if s.snoutbook_play_optin_url or job == "preview-invite":
        try:
            invite = play_invite_kind(s.snoutbook_play_optin_url)
        except ValueError as e:
            print(e, file=sys.stderr)
            if job in ("preview-invite", "invite-waitlist"):
                return 2
            print("invite: skipped", file=sys.stderr)  # the other jobs still run
    if job.startswith("preview"):
        key = read_secret(s.resend_key_file, "RESEND_KEY_FILE")
        kind = {"preview-waitlist": WAITLIST, "preview-invite": invite}.get(job) or WELCOME
        resend(key, kind.build)(rest[0], f"{kind.name}-preview-{int(time.time())}")
        print("preview sent")
        return 0
    if job == "export-waitlist" and sys.stdout.isatty():
        print("export-waitlist prints addresses: redirect it to a file.", file=sys.stderr)
        return 2
    db, _ = shared(s)
    if job == "export-waitlist":
        n = export(db, sys.stdout)
        print(f"{n} address(es) written", file=sys.stderr)
        return 0
    if job == "invite-waitlist":
        if not rest:
            n, later = invites(db, queue=False)
            print(f"{n} exported address(es) would be invited. Add --send to do it.")
        elif invite is None:
            print("Set SNOUTBOOK_PLAY_OPTIN_URL first: the invite carries it.", file=sys.stderr)
            return 2
        else:
            n, later = invites(db, queue=True)
            print(f"queued {n} invite(s)")
            if not s.play_invites:
                print("PLAY_INVITES is off: run `drain` to send them.")
        if later:
            print(f"{later} address(es) not in a CSV yet: run export-waitlist and upload it first.")
        print(status(db, invite or play_invite_kind(OPTIN_PREFIX + "x")))
        return 0
    if job == "backfill":
        if not rest:
            print(f"{backfill(db, queue=False)} account(s) would be queued. Add --send to do it.")
            return 0
        print(f"queued {backfill(db, queue=True)} account(s)")
        if not s.welcome_emails:
            print("WELCOME_EMAILS is off: run `drain` to send them.")
    elif job == "drain":
        key, today = read_secret(s.resend_key_file, "RESEND_KEY_FILE"), Day()
        for kind in (k for k in (WELCOME, invite, WAITLIST) if k is not None):
            n = drain(
                db,
                resend(key, kind.build),
                kind=kind,
                per_hour=s.welcome_per_hour,
                per_day=s.welcome_per_day,
                today=today,
            )
            print(f"{kind.name}: sent {n}")
    print(f"today, with Auth's: at least {sent(db)[1]}; ours stop at {s.welcome_per_day}")
    print(status(db))
    print(status(db, WAITLIST))
    print(status(db, invite or play_invite_kind(OPTIN_PREFIX + "x")))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
