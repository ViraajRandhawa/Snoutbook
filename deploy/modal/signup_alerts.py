"""Email the owner when someone signs up.

Runs inside `report_alerts` (every 30 minutes). A signup is a `users/{uid}` profile
(the app writes it at first sign-in, `createdAt` a server timestamp) newer than the
watermark in `ops/signup_alerts`. The first run only sets the watermark to now, so
there is no backlog. One email lists the run's new users; the watermark moves only
after the send succeeded, so a failed send is retried by the next run.

Profiles, not Auth users: the service account has Firestore access only
(roles/datastore.user). The sign-in method comes from Auth when the account may
read it (roles/firebaseauth.viewer) and is left out otherwise.
"""

from __future__ import annotations

import datetime as dt
import hashlib
from collections.abc import Callable
from typing import Any

from dog_purge import FieldFilter
from report_alerts import IST, MAX_PER_EMAIL

USERS = "users"
STATE = ("ops", "signup_alerts")
METHODS = {"google.com": "Google", "apple.com": "Apple", "password": "email and password",
           "phone": "phone"}


def auth_method(uid: str) -> str | None:
    """How they sign in, or None if Auth cannot be read."""
    try:
        from firebase_admin import auth

        ids = [p.provider_id for p in auth.get_user(uid).provider_data]
    except Exception:  # no permission, or the account is already gone
        return None
    return ", ".join(METHODS.get(i, i) for i in ids) or None


def _name(data: dict[str, Any]) -> str:
    # The user typed it: one line, and short enough for a subject.
    return " ".join(str(data.get("displayName") or "").split())[:60]


def compose(
    users: list[tuple[str, dict[str, Any], bool]],
    total: int,
    method: Callable[[str], str | None],
) -> tuple[str, str]:
    """(subject, plain-text body) for (uid, profile, has a dog). No uids, no emails."""
    n = len(users)
    subject = (f"New Snoutbook signup: {_name(users[0][1]) or 'someone'}" if n == 1
               else f"{n} new Snoutbook signups")
    lines = []
    for uid, data, has_dog in users:
        at = data["createdAt"].astimezone(IST).strftime("%d %b %H:%M IST")
        how = method(uid)
        parts = [_name(data) or "someone", *([f"signed in with {how}"] if how else []),
                 "has added a dog" if has_dog else "no dog added yet"]
        lines.append(f"- {at}: {', '.join(parts)}")
    lines += ["", f"Users in total: {total}"]
    return subject, "\n".join(lines)


def send_signups(
    db: Any,
    send: Callable[[str, str, str], None],
    *,
    now: dt.datetime | None = None,
    dry_run: bool = True,
    method: Callable[[str], str | None] = auth_method,
    log: Callable[[str], None] = print,
) -> int:
    """Returns how many signups were sent (or would be). `send` raises on failure."""
    state = db.collection(STATE[0]).document(STATE[1])

    def move_to(when: dt.datetime) -> None:
        b = db.batch()
        b.set(state, {"since": when})
        b.commit()

    since = (state.get().to_dict() or {}).get("since")
    if since is None:
        # Written in a dry run too, so going live later does not mail an old backlog.
        move_to(now or dt.datetime.now(dt.timezone.utc))
        log("signups: first run, watermark set, nothing sent")
        return 0
    snaps = db.collection(USERS).where(filter=FieldFilter("createdAt", ">", since)).stream()
    new = sorted(((s.id, s.to_dict() or {}) for s in snaps),
                 key=lambda u: (u[1]["createdAt"], u[0]))[:MAX_PER_EMAIL]
    if not new:
        log("signups: none new")
        return 0
    dogs = db.collection("dogs")
    rows = [
        (uid, data, any(True for _ in dogs.where(
            filter=FieldFilter("registeredBy", "==", uid)).limit(1).select([]).stream()))
        for uid, data in new
    ]
    # An aggregation: one read per 1000 users, not one per user.
    total = int(db.collection(USERS).count().get()[0][0].value)
    subject, text = compose(rows, total, method)
    if dry_run:
        log(f"signups: DRY RUN, not sending {len(new)}")
        return len(new)
    # Resend refuses a reused key with a different body, so the key covers the body.
    key = "signup-" + hashlib.sha256(
        "\n".join([*(u for u, _ in new), subject, text]).encode()).hexdigest()[:32]
    send(subject, text, key)
    move_to(new[-1][1]["createdAt"])
    log(f"signups: sent {len(new)}")
    return len(new)
