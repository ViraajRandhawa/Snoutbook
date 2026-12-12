"""Snoutbook upkeep on Modal: the deletions the privacy policy puts a time on.

Deploy from the repo root:  modal deploy deploy/modal/snoutbook_upkeep.py

An app of its own because `spend_guard` stops all of snoutbook-ai, its crons with
it, and these must go on (ADR-0040): `expire_confirmations` (what it does is in that
file) every six hours, so a scan receipt, which expires after 24 hours, is gone
within about 31. Since the sb23 launch review (B2) the jobs a stop must not take
with it live here too: `report_alerts` every 30 minutes (reports to reports@,
Apple expects action within 24 h; then the signup email), `purge_deleted` daily
(dogs an open report held back, ADR-0030) and `recount_scores` after it
(ADR-0031). None has a web endpoint; each takes an eighth or a quarter core for
seconds at a time: cents a month, inside the free credit the guard leaves. If
the workspace's own spend limit stops it too, see DEPLOY.md, "If upkeep stops".
"""

from __future__ import annotations

import os
import pathlib
import subprocess
import sys
from collections.abc import Callable
from typing import Any

import modal

# A dry run logs what it would do. Live since ADR-0036's first dry run was read.
EXPIRE_CONFIRMATIONS_LIVE = True
# Live since its first dry run was read on 2026-12-02 (ADR-0043, DEPLOY.md): 0 photos,
# 0 reports past 358 days (0 never settled), 0 settled reports to clear.
ACCOUNT_LEFTOVERS_LIVE = True
# Live from the start (ADR-0045): it deletes only photos marked draft, which the
# rules let nobody read and nobody mark on a dog that exists.
DRAFT_PHOTOS_LIVE = True
# The daily held-delete job only logs what it would delete until this is True. Flip it
# in a reviewed commit once a dry run's log has been read (ADR-0030).
PURGE_LIVE = False
# Off until the first dry run's summary has been read in the Modal logs (ADR-0031).
RECOUNT_LIVE = False
# Off until snoutbook.in is verified in Resend; a dry run logs the subject it would send.
REPORT_ALERTS_LIVE = True
# One email per run listing new users, to SIGNUPS_TO (else REPORTS_TO).
SIGNUP_ALERTS_LIVE = True
FIREBASE_PROJECT_ID = "pawid-app-dev2"

HERE = pathlib.Path(__file__).resolve().parent
# The purge and the recount share the service's own modules. Modal re-imports this
# file inside the container, where it sits at /root/snoutbook_upkeep.py; the local
# path is only needed at deploy time.
SERVICE_ADMIN = (
    pathlib.Path(__file__).resolve().parents[2] / "ai-service" / "app" / "admin"
    if modal.is_local()
    else pathlib.Path("/srv/admin")
)

# A by-hand `modal deploy` is refused while the ADR-0040 cutoff is unset.
if modal.is_local() and sys.argv[1:2] == ["deploy"]:
    subprocess.run([sys.executable, str(HERE / "check_cutoff.py")], check=True)

image = (
    modal.Image.debian_slim(python_version="3.11")
    .pip_install("firebase-admin==6.5.0")
    .env({"PYTHONUNBUFFERED": "1"})
    .add_local_file(str(HERE / "expire_confirmations.py"), "/root/expire_confirmations.py")
    .add_local_file(str(HERE / "account_leftovers.py"), "/root/account_leftovers.py")
    .add_local_file(str(HERE / "draft_photos.py"), "/root/draft_photos.py")
    .add_local_file(str(HERE / "purge_deleted.py"), "/root/purge_deleted.py")
    .add_local_file(str(SERVICE_ADMIN / "dog_purge.py"), "/root/dog_purge.py")
    .add_local_file(str(HERE / "recount_scores.py"), "/root/recount_scores.py")
    .add_local_file(str(SERVICE_ADMIN / "scoreboard.py"), "/root/scoreboard.py")
    .add_local_file(str(HERE / "report_alerts.py"), "/root/report_alerts.py")
    .add_local_file(str(HERE / "signup_alerts.py"), "/root/signup_alerts.py")
)
app = modal.App("snoutbook-upkeep")


@app.function(
    image=image,
    secrets=[modal.Secret.from_name("snoutbook-firebase")],
    # 03:30, 09:30, 15:30 and 21:30 in India.
    schedule=modal.Cron("0 4,10,16,22 * * *"),
    cpu=0.25,
    memory=512,
    timeout=600,
    retries=0,
)
def expire_confirmations():
    """Expired receipts and offers, stale and orphaned confirmations, and what
    deleted accounts left, and registration photos nobody registered (ADR-0045).
    Every job runs even if an earlier one fails."""
    import firebase_admin
    from account_leftovers import account_leftovers
    from draft_photos import draft_photos
    from expire_confirmations import expire_confirmations as run
    from firebase_admin import firestore

    # The Admin SDK finds the Firestore-only service account through this variable.
    path = pathlib.Path("/tmp/firebase-sa.json")
    path.touch(mode=0o600)
    path.write_text(os.environ["FIREBASE_SA_JSON"])
    os.environ["GOOGLE_APPLICATION_CREDENTIALS"] = str(path)
    if not firebase_admin._apps:
        firebase_admin.initialize_app(options={"projectId": FIREBASE_PROJECT_ID})
    db = firestore.client()
    failures = []
    for job, dry_run in (
        (run, not EXPIRE_CONFIRMATIONS_LIVE),
        (account_leftovers, not ACCOUNT_LEFTOVERS_LIVE),
        (draft_photos, not DRAFT_PHOTOS_LIVE),
    ):
        try:
            job(db, dry_run=dry_run)
        except Exception as e:
            # google.api_core errors don't pickle; Modal would show only that.
            failures.append(f"{job.__name__}: {type(e).__name__}: {e}")
            print(failures[-1])
    if failures:
        raise RuntimeError("; ".join(failures))


def _run_firestore_job(run: Callable[..., Any], *args: Any, **kwargs: Any) -> None:
    """Call ``run(client, *args, **kwargs)`` with the Admin SDK's Firestore client.

    A google.api_core error (FailedPrecondition for a missing index, say) does not
    pickle, so Modal would report only a SerializationError. Print the real
    message and raise a plain RuntimeError that carries it instead.
    """
    sa = os.environ.get("FIREBASE_SA_JSON", "")
    if sa:
        path = pathlib.Path("/tmp/firebase-sa.json")
        old = os.umask(0o077)
        try:
            path.write_text(sa)
        finally:
            os.umask(old)
        os.environ["GOOGLE_APPLICATION_CREDENTIALS"] = str(path)
    import firebase_admin
    from firebase_admin import firestore

    if not firebase_admin._apps:
        firebase_admin.initialize_app(options={"projectId": FIREBASE_PROJECT_ID})
    try:
        run(firestore.client(), *args, **kwargs)
    except Exception as e:
        message = f"{type(e).__name__}: {e}"
        print(message)
        raise RuntimeError(message) from None


@app.function(
    image=image,
    secrets=[modal.Secret.from_name("snoutbook-firebase")],
    # 03:00 in India, when moderators are done for the day.
    schedule=modal.Cron("30 21 * * *"),
    cpu=0.25,
    memory=512,
    timeout=600,
    retries=0,
)
def purge_deleted():
    """Finish deleting dogs an open report held back (ADR-0030)."""
    from purge_deleted import purge_deleted as run

    _run_firestore_job(run, dry_run=not PURGE_LIVE)


@app.function(
    image=image,
    secrets=[modal.Secret.from_name("snoutbook-firebase")],
    # 03:15 in India, after purge_deleted, so tonight's deletes already count.
    schedule=modal.Cron("45 21 * * *"),
    cpu=0.25,
    memory=512,
    timeout=600,
    retries=0,
)
def recount_scores():
    """Recount the pack board from its records (ADR-0031)."""
    from recount_scores import recount_scores as run

    _run_firestore_job(run, dry_run=not RECOUNT_LIVE)


@app.function(
    image=image,
    # snoutbook-resend: RESEND_API_KEY (send-only, domain snoutbook.in), MAIL_FROM, REPORTS_TO, and
    # optionally SIGNUPS_TO.
    secrets=[modal.Secret.from_name("snoutbook-firebase"), modal.Secret.from_name("snoutbook-resend")],
    # Apple expects action on a report within 24 h; half an hour late at most.
    schedule=modal.Period(minutes=30),
    cpu=0.125,
    memory=256,
    timeout=120,
    retries=0,
)
def report_alerts():
    """Email reports@ about new reports (F-016), then the owner about new signups."""
    from report_alerts import resend_sender, send_alerts
    from signup_alerts import send_signups

    send = resend_sender(
        os.environ.get("RESEND_API_KEY", ""),
        os.environ.get("MAIL_FROM", ""),
        os.environ.get("REPORTS_TO", ""),
    )
    try:
        _run_firestore_job(
            send_alerts, send, project_id=FIREBASE_PROJECT_ID, dry_run=not REPORT_ALERTS_LIVE
        )
    finally:  # a failing report email must not hold the signup one back
        signups = resend_sender(
            os.environ.get("RESEND_API_KEY", ""),
            os.environ.get("MAIL_FROM", ""),
            os.environ.get("SIGNUPS_TO") or os.environ.get("REPORTS_TO", ""),
        )
        _run_firestore_job(send_signups, signups, dry_run=not SIGNUP_ALERTS_LIVE)
