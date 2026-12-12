"""Snoutbook AI service on Modal (since 2026-11-16; see DEPLOY.md here).

Deploy from the repo root:  modal deploy deploy/modal/snoutbook_ai.py

Cost rules, which come from the owner ("my card should never be charged; the
service can stop"):
- one container at most (max_containers=1), 2 cores / 3 GiB, scale to zero
  after 2 idle minutes, 60 s per request;
- `spend_guard` runs hourly and stops this whole app once the month's metered
  cost reaches STOP_AT_USD, well inside the $30 monthly credit. The workspace's
  own spend limit (dashboard, Usage & Billing) is the second lock.
- `purge_deleted`, `recount_scores` and `report_alerts` (with the signup
  emails) are not here: they run in snoutbook_upkeep.py, which the guard
  doesn't stop, so reports keep reaching reports@ (Apple's 24-hour duty) and
  held deletes keep finishing after a stop (sb23 launch review, B2).
The expiry of scan receipts and confirmations is not here: it must go on after the
guard stops this app, so it is an app of its own (snoutbook_upkeep.py, ADR-0040).

Since sb34 (ADR-0053) this is berry's fallback on the Supabase backend: the same
database, storage and token check as berry, and the same explicit-photo filter,
so a scan, a dog photo or a profile photo still goes through while berry is down.
No background work runs here (no welcome emails, no upkeep, no index listener).
"""

from __future__ import annotations

import os
import pathlib
import subprocess
import sys
import time
from typing import Any

import modal

APP_NAME = "snoutbook-ai"
STOP_AT_USD = 27.0  # metered this month, whole workspace; the free credit is $30 (was 20 until subfix took $21 of it, 2026-12)
FIREBASE_PROJECT_ID = "pawid-app-dev2"
# The explicit-photo filter berry runs (ACTIVE_NSFW in deploy/berry/compose.yaml).
ACTIVE_NSFW = "nsfw-marqo-vit-tiny-384-v1"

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
        f"build_breed('{MODELS['ACTIVE_BREED']}'); "
        f"from app.pipeline.nsfw import build_nsfw; build_nsfw('{ACTIVE_NSFW}')\""
    )
    .env(
        {
            "ENV": "dev",
            "FIREBASE_PROJECT_ID": FIREBASE_PROJECT_ID,
            "FIREBASE_STORAGE_BUCKET": "pawid-app-dev2.firebasestorage.app",
            "STUB_PIPELINE": "false",
            "AUTH_ENABLED": "true",
            "BACKEND": "supabase",
            "ACTIVE_NSFW": ACTIVE_NSFW,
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

app = modal.App(APP_NAME)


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


def _use_supabase_secret() -> None:
    # The service reads its Supabase secrets from files (config.py), as on
    # berry; they arrive here as the snoutbook-supabase Modal secret.
    old = os.umask(0o077)
    try:
        for var, file_var, name in (
            ("SUPABASE_DB_URL", "SUPABASE_DB_URL_FILE", "db-url"),
            ("SUPABASE_SERVICE_KEY", "SUPABASE_SERVICE_KEY_FILE", "service-key"),
            ("APNS_P8", "APNS_KEY_FILE", "apns.p8"),
        ):
            value = os.environ.pop(var, "")
            if value:
                path = pathlib.Path("/tmp/supabase") / name
                path.parent.mkdir(exist_ok=True)
                path.write_text(value)
                os.environ[file_var] = str(path)
    finally:
        os.umask(old)


@app.function(
    image=image,
    # snoutbook-supabase: SUPABASE_URL, SUPABASE_DB_URL, SUPABASE_SERVICE_KEY,
    # APNS_P8, APNS_KEY_ID, APNS_TEAM_ID (DEPLOY.md).
    secrets=[modal.Secret.from_name("snoutbook-firebase"), modal.Secret.from_name("snoutbook-supabase")],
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
    _use_supabase_secret()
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
