"""Snoutbook upkeep on Modal: the deletions the privacy policy puts a time on.

Deploy from the repo root:  modal deploy deploy/modal/snoutbook_upkeep.py

An app of its own because `spend_guard` stops all of snoutbook-ai, its crons with
it, and these must go on (ADR-0040): `expire_confirmations` (what it does is in that
file) every six hours, so a scan receipt, which expires after 24 hours, is gone
within about 31. It has no web endpoint and a quarter core for seconds at a time:
under one cent a month, inside the free credit the guard leaves ($20 of $30). If
the workspace's own spend limit stops it too, see DEPLOY.md, "If upkeep stops".
"""

from __future__ import annotations

import os
import pathlib
import subprocess
import sys

import modal

# A dry run logs what it would do. Live since ADR-0036's first dry run was read.
EXPIRE_CONFIRMATIONS_LIVE = True
# Live since its first dry run was read on 2026-12-02 (ADR-0043, DEPLOY.md): 0 photos,
# 0 reports past 358 days (0 never settled), 0 settled reports to clear.
ACCOUNT_LEFTOVERS_LIVE = True
# Live from the start (ADR-0045): it deletes only photos marked draft, which the
# rules let nobody read and nobody mark on a dog that exists.
DRAFT_PHOTOS_LIVE = True
FIREBASE_PROJECT_ID = "pawid-app-dev2"

HERE = pathlib.Path(__file__).resolve().parent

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
