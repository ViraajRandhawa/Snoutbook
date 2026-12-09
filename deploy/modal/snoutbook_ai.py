"""Snoutbook AI service on Modal (since 2026-11-16; see DEPLOY.md here).

Deploy from the repo root:  modal deploy deploy/modal/snoutbook_ai.py

Cost rules, which come from the owner ("my card should never be charged; the
service can stop"):
- one container at most (max_containers=1), 2 cores / 3 GiB, scale to zero
  after 2 idle minutes, 60 s per request;
- `spend_guard` runs hourly and stops this whole app once the month's metered
  cost reaches STOP_AT_USD, well inside the $30 monthly credit. The workspace's
  own spend limit (dashboard, Usage & Billing) is the second lock.
- `purge_deleted` runs daily on a quarter core: it finishes deleting dogs an
  open report held back when their owner deleted them (ADR-0030; archived dogs
  are kept). It stays a dry run until PURGE_LIVE is True. The delete itself
  runs at once in the web app (`DELETE /v1/dogs/{dogId}`), whatever this says.
- `recount_scores` runs daily just after it: it recounts the pack board from
  its records so archived and deleted dogs stop counting (ADR-0031). It stays a
  dry run until RECOUNT_LIVE is True.
- `report_alerts` runs every 30 minutes on an eighth of a core: one email to
  reports@ listing new reports (F-016), through Resend. It stays a dry run
  until REPORT_ALERTS_LIVE is True, which needs the domain verified in Resend.
  The same run then emails new signups (signup_alerts.py, SIGNUP_ALERTS_LIVE).
The expiry of scan receipts and confirmations is not here: it must go on after the
guard stops this app, so it is an app of its own (snoutbook_upkeep.py, ADR-0040).
"""

from __future__ import annotations

import os
import pathlib
import subprocess
import sys
import time
from collections.abc import Callable
from typing import Any

import modal

APP_NAME = "snoutbook-ai"
STOP_AT_USD = 27.0  # metered this month, whole workspace; the free credit is $30 (was 20 until subfix took $21 of it, 2026-12)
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

# Modal re-imports this file inside the container, where it sits at
# /root/snoutbook_ai.py; the local paths are only needed at deploy time.
SERVICE = (
    pathlib.Path(__file__).resolve().parents[2] / "ai-service"
    if modal.is_local()
    else pathlib.Path("/srv")
)


def _models_env() -> dict[str, str]:
    """ACTIVE_* and PIPELINE_VERSION from ai-service/models.env, the file berry
    reads too (ADR-0032), so the two backends can't drift onto different models."""
    values: dict[str, str] = {}
    for line in (SERVICE / "models.env").read_text().splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            key, _, value = line.partition("=")
            values[key.strip()] = value.strip()
    return values


MODELS = _models_env()

image = (
    modal.Image.debian_slim(python_version="3.11")
    .apt_install("libgomp1")
    .env(
        {
            "PYTHONUNBUFFERED": "1",
            "HF_HOME": "/srv/.cache/huggingface",
            "TORCH_HOME": "/srv/.cache/torch",
            "XDG_CACHE_HOME": "/srv/.cache",
        }
    )
    .pip_install(
        "torch==2.5.1",
        "torchvision==0.20.1",
        index_url="https://download.pytorch.org/whl/cpu",
    )
    .pip_install_from_requirements(str(SERVICE / "requirements.txt"))
    .pip_install_from_requirements(str(SERVICE / "requirements-ml.txt"))
    .add_local_dir(str(SERVICE / "app"), "/srv/app", copy=True)
    .add_local_dir(str(SERVICE / "scripts"), "/srv/scripts", copy=True)
    .add_local_file(str(SERVICE / "models.env"), "/srv/models.env", copy=True)
    .workdir("/srv")
    # Bake the weights so a cold start reads them from the image (as the
    # Cloud Run Dockerfile did): the cascade needs both detectors.
    .run_commands(
        "cd /srv && python -c \"from app.pipeline.registry import build_detector, "
        "build_embedder, build_breed; build_detector('ssdlite-mnv3-v1'); "
        f"build_detector('fasterrcnn-mnv3-v1'); build_embedder('{MODELS['ACTIVE_EMBEDDER']}'); "
        f"build_breed('{MODELS['ACTIVE_BREED']}')\""
    )
    .env(
        {
            "ENV": "dev",
            "FIREBASE_PROJECT_ID": FIREBASE_PROJECT_ID,
            "FIREBASE_STORAGE_BUCKET": "pawid-app-dev2.firebasestorage.app",
            "STUB_PIPELINE": "false",
            "AUTH_ENABLED": "true",
            # The breed gate (ADR-0035): `BREED_GATE=off modal deploy ...` turns it
            # off (an env layer only, the weights layer is reused).
            "BREED_GATE": os.environ.get("BREED_GATE", "on"),
            # Learned photos from approved "yes" confirmations (ADR-0036):
            # `LEARN_CONFIRMATIONS=off modal deploy ...` is the kill switch.
            "LEARN_CONFIRMATIONS": os.environ.get("LEARN_CONFIRMATIONS", "on"),
            # ACTIVE_DETECTOR, ACTIVE_EMBEDDER, ACTIVE_BREED, PIPELINE_VERSION.
            **MODELS,
        }
    )
)

HERE = pathlib.Path(__file__).resolve().parent if modal.is_local() else pathlib.Path("/root")

# A by-hand `modal deploy` is refused while the ADR-0040 cutoff is unset.
if modal.is_local() and sys.argv[1:2] == ["deploy"]:
    subprocess.run([sys.executable, str(HERE / "check_cutoff.py")], check=True)

# Every container re-imports this file, and the import reads models.env
# (MODELS above), so every image must carry it, not just the ML one. The guard
# talks to Modal through the SDK that Modal puts in every container; it does not
# shell out to the `modal` CLI (BUG-043).
guard_image = (
    modal.Image.debian_slim(python_version="3.11")
    .add_local_file(str(HERE / "spend_guard.py"), "/root/spend_guard.py")
    .add_local_file(str(HERE / "report_alerts.py"), "/root/report_alerts.py")
    .add_local_file(str(SERVICE / "models.env"), "/srv/models.env")
)

# The purge needs only the Admin SDK and its own module, not the ML image.
purge_image = (
    modal.Image.debian_slim(python_version="3.11")
    .pip_install("firebase-admin==6.5.0")
    .env({"PYTHONUNBUFFERED": "1"})
    .add_local_file(str(HERE / "purge_deleted.py"), "/root/purge_deleted.py")
    .add_local_file(str(SERVICE / "app" / "admin" / "dog_purge.py"), "/root/dog_purge.py")
    .add_local_file(str(HERE / "recount_scores.py"), "/root/recount_scores.py")
    .add_local_file(str(SERVICE / "app" / "admin" / "scoreboard.py"), "/root/scoreboard.py")
    .add_local_file(str(HERE / "report_alerts.py"), "/root/report_alerts.py")
    .add_local_file(str(HERE / "signup_alerts.py"), "/root/signup_alerts.py")
    .add_local_file(str(SERVICE / "models.env"), "/srv/models.env")
)

app = modal.App(APP_NAME)


def _run_firestore_job(run: Callable[..., Any], *args: Any, **kwargs: Any) -> None:
    """Call ``run(client, *args, **kwargs)`` with the Admin SDK's Firestore client.

    A google.api_core error (FailedPrecondition for a missing index, say) does not
    pickle, so Modal would report only a SerializationError. Print the real
    message and raise a plain RuntimeError that carries it instead.
    """
    _use_firebase_secret()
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


def _use_firebase_secret() -> None:
    # The Firebase Admin SDK finds credentials through this variable; the key
    # (Firestore-only service account) arrives as a Modal secret.
    sa = os.environ.get("FIREBASE_SA_JSON", "")
    if sa:
        path = "/tmp/firebase-sa.json"
        old = os.umask(0o077)
        try:
            pathlib.Path(path).write_text(sa)
        finally:
            os.umask(old)
        os.environ["GOOGLE_APPLICATION_CREDENTIALS"] = path


@app.function(
    image=image,
    secrets=[modal.Secret.from_name("snoutbook-firebase")],
    cpu=2.0,
    memory=3072,
    max_containers=1,
    scaledown_window=120,
    timeout=60,
)
@modal.concurrent(max_inputs=8)
@modal.asgi_app(label="snoutbook-ai")
def serve():
    _use_firebase_secret()
    from app.main import create_app

    return create_app()


@app.function(
    image=guard_image,
    # snoutbook-resend: the stop email goes to SIGNUPS_TO, else REPORTS_TO.
    secrets=[modal.Secret.from_name("snoutbook-guard"), modal.Secret.from_name("snoutbook-resend")],
    schedule=modal.Period(hours=1),
    cpu=0.125,
    memory=256,
    # Above the guard's own worst case (retries, spend_guard.py): a run Modal kills
    # stops nothing.
    timeout=900,
)
def spend_guard():
    """Stop the whole app when this month's metered cost reaches STOP_AT_USD.

    Inside a Modal container the CLI and `Client.from_env()` ignore MODAL_TOKEN_ID
    and MODAL_TOKEN_SECRET and act as the container itself, which can't read the
    workspace's billing. When `modal billing summary` exited 1 (21 and 22 Nov) the guard
    never got as far as its fail-closed check (BUG-043). Build a client from the
    snoutbook-guard token explicitly and use it for both the read and the stop.
    """
    from spend_guard import run_guard

    token_id = os.environ.get("MODAL_TOKEN_ID", "")
    token_secret = os.environ.get("MODAL_TOKEN_SECRET", "")
    if not (token_id and token_secret):
        # Nothing to read billing or stop the app with: fail loudly so Modal emails.
        raise RuntimeError("snoutbook-guard secret has no MODAL_TOKEN_ID / MODAL_TOKEN_SECRET")
    client = modal.Client.from_credentials(token_id, token_secret)

    def read_summary() -> Any:
        return modal.Workspace.from_context(client=client).billing.summary()

    def stop_app() -> None:
        modal.App.lookup(APP_NAME, client=client).stop(client=client)

    def notify(subject: str, text: str) -> None:
        from report_alerts import resend_sender

        send = resend_sender(
            os.environ.get("RESEND_API_KEY", ""),
            os.environ.get("MAIL_FROM", ""),
            os.environ.get("SIGNUPS_TO") or os.environ.get("REPORTS_TO", ""),
        )
        send(subject, text, f"spend-guard-stop-{time.strftime('%Y-%m')}")

    run_guard(read_summary, stop_app, STOP_AT_USD, notify=notify)


@app.function(
    image=purge_image,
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
    image=purge_image,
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
    image=purge_image,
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
