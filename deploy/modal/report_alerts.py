"""Email reports@ when someone files a report (F-016; Apple expects action within 24 h).

Every run (Modal, every 30 minutes) reads `reports/` created in the last LOOKBACK,
leaves out the ones that already have a marker in `reportAlerts/{reportId}`, and sends
ONE email listing the rest through Resend. Then it writes their markers. If the send
fails, no markers are written and the next run tries again. If the markers fail after
the send, the next run sends the same email again: a duplicate, never a missed report.

The email names the reason, the kind of target, the ids and a console link. Nothing
the people involved wrote or who they are: no bodySnapshot (a comment, or the dog's
name, area and notes), no reporterId, no authorId. The triager reads those in the
console, so they never pass through a third-party mail service.

Pure functions over a Firestore-shaped client and a `send` callable, so the tests run
on the in-memory fake in test_purge_deleted.py.
"""

from __future__ import annotations

import datetime as dt
import hashlib
import json
import urllib.error
import urllib.request
from collections import Counter
from collections.abc import Callable
from dataclasses import dataclass, field
from typing import Any

from dog_purge import FieldFilter

REPORTS = "reports"
MARKERS = "reportAlerts"
# Reports older than this are left to the console. Longer than any outage the job
# should cover, short enough that each run reads a few docs only.
LOOKBACK = dt.timedelta(days=3)
# A marker only has to outlive LOOKBACK; a TTL policy on reportAlerts.expireAt
# deletes it after that.
MARKER_TTL = dt.timedelta(days=30)
# One email lists at most this many; the rest go in the next run's email.
MAX_PER_EMAIL = 50
IST = dt.timezone(dt.timedelta(hours=5, minutes=30))
RESEND_URL = "https://api.resend.com/emails"


@dataclass
class AlertOutcome:
    found: int = 0
    already: int = 0
    sent: list[str] = field(default_factory=list)
    dry_run: bool = True

    def summary(self) -> str:
        verb = "would send" if self.dry_run else "sent"
        return (f"{self.found} report(s) in the last {LOOKBACK.days} d, "
                f"{self.already} already alerted, {verb} {len(self.sent)}")


FLOOD_FROM_ONE = 5  # reports in one email from one account that get a warning line


def pending(db: Any, now: dt.datetime) -> tuple[list[tuple[str, dict[str, Any]]], int, int]:
    """New reports without a marker, oldest first, plus counts (found, already)."""
    since = now - LOOKBACK
    snaps = db.collection(REPORTS).where(filter=FieldFilter("createdAt", ">=", since)).stream()
    found, already, out = 0, 0, []
    for snap in snaps:
        found += 1
        if db.collection(MARKERS).document(snap.id).get().exists:
            already += 1
            continue
        out.append((snap.id, snap.to_dict() or {}))
    out.sort(key=lambda r: (r[1].get("createdAt") or since, r[0]))
    return out, found, already


def console_link(project_id: str, report_id: str) -> str:
    return (f"https://console.firebase.google.com/project/{project_id}"
            f"/firestore/databases/-default-/data/~2F{REPORTS}~2F{report_id}")


def compose(reports: list[tuple[str, dict[str, Any]]], project_id: str) -> tuple[str, str]:
    """(subject, plain-text body). Only ids, reason and kind: see the module docstring."""
    reasons = Counter(d.get("reason", "?") for _, d in reports)
    what = ", ".join(f"{n} {r}" if n > 1 else r for r, n in reasons.most_common())
    n = len(reports)
    subject = f"Snoutbook: {n} new report{'s' if n > 1 else ''} ({what})"
    lines = [
        f"{n} new report{'s' if n > 1 else ''} in {project_id}. "
        "Act within 24 h of each one (App Store guideline 1.2).",
        "",
    ]
    for rid, d in reports:
        when = d.get("createdAt")
        at = when.astimezone(IST).strftime("%d %b %H:%M IST") if isinstance(when, dt.datetime) else "?"
        target = d.get("targetType", "?")
        ids = f"dog {d.get('dogId', '?')}"
        if target == "comment":
            ids += f", comment {d.get('commentId', '?')}"
        lines += [
            f"- {at}: {d.get('reason', '?')}, on a {target} ({ids})",
            f"  {console_link(project_id, rid)}",
        ]
    # The rules can't cap reports per person until an app build writes a counter
    # (sb23 launch review, S7), so say when one account filed many of these. Still
    # no identity in the email: the reporterId is on each report in the console.
    top = Counter(d.get("reporterId") for _, d in reports if d.get("reporterId")).most_common(1)
    if top and top[0][1] >= FLOOD_FROM_ONE:
        lines += [
            "",
            f"{top[0][1]} of these came from one account: likely report spam. Compare "
            "reporterId in the console and block it if so.",
        ]
    lines += [
        "",
        "Set handledAt on the report once dealt with; an open report holds its dog or "
        "comment back from deletion (ADR-0030).",
    ]
    return subject, "\n".join(lines)


def send_alerts(
    db: Any,
    send: Callable[[str, str, str], None],
    *,
    project_id: str,
    now: dt.datetime | None = None,
    dry_run: bool = True,
    log: Callable[[str], None] = print,
) -> AlertOutcome:
    """`send(subject, text, idempotency_key)` raises on failure."""
    now = now or dt.datetime.now(dt.timezone.utc)
    new, found, already = pending(db, now)
    chosen = new[:MAX_PER_EMAIL]
    out = AlertOutcome(found=found, already=already, dry_run=dry_run)
    if not chosen:
        log(out.summary())
        return out
    subject, text = compose(chosen, project_id)
    ids = [rid for rid, _ in chosen]
    out.sent = ids
    if dry_run:
        log(f"DRY RUN, not sending: {subject}")
        log(out.summary())
        return out
    # The same set of reports gives the same key, so a resend after a lost marker
    # write is dropped by Resend (it keeps keys for 24 h).
    key = "report-alert-" + hashlib.sha256(",".join(ids).encode()).hexdigest()[:32]
    send(subject, text, key)
    b = db.batch()
    for rid in ids:
        # set, not create: an overlapping run must not fail the whole batch.
        b.set(db.collection(MARKERS).document(rid), {
            "sentAt": now,
            "expireAt": now + MARKER_TTL,
        })
    b.commit()
    log(out.summary())
    return out


def resend_sender(api_key: str, mail_from: str, to: str) -> Callable[[str, str, str], None]:
    """A `send` for send_alerts that posts to Resend's API (stdlib only)."""
    if not (api_key and mail_from and to):
        raise ValueError("RESEND_API_KEY, MAIL_FROM and REPORTS_TO must all be set")

    def send(subject: str, text: str, idempotency_key: str) -> None:
        req = urllib.request.Request(
            RESEND_URL,
            data=json.dumps({"from": mail_from, "to": [to], "subject": subject,
                             "text": text}).encode(),
            headers={
                "Authorization": f"Bearer {api_key}",
                "Content-Type": "application/json",
                "Idempotency-Key": idempotency_key,
                # Resend sits behind Cloudflare, which refuses urllib's default agent.
                "User-Agent": "snoutbook-report-alerts/1",
            },
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=20) as r:
                r.read()
        except urllib.error.HTTPError as e:
            # The body says why (unverified domain, bad key); the key itself never prints.
            raise RuntimeError(f"Resend {e.code}: {e.read()[:300]!r}") from None

    return send
