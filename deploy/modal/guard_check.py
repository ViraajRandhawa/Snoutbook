"""Pre-deploy check: can the snoutbook-guard token read this month's billing?

    modal run deploy/modal/guard_check.py

The deploy workflow (.github/workflows/modal-deploy.yml) runs this before
`modal deploy` and stops if it fails. It runs in a small container with the
real `snoutbook-guard` secret, and reads billing exactly the way `spend_guard`
does (a client built from that token, BUG-043), so a pass means the guard will
work once deployed. It never stops or changes anything. A separate app, so the
check doesn't build the service's ML image.
"""

from __future__ import annotations

import os
import pathlib
from typing import Any

import modal

STOP_AT_USD = 27.0  # keep in step with snoutbook_ai.STOP_AT_USD (checked by a test)

HERE = pathlib.Path(__file__).resolve().parent if modal.is_local() else pathlib.Path("/root")

image = modal.Image.debian_slim(python_version="3.11").add_local_file(
    str(HERE / "spend_guard.py"), "/root/spend_guard.py"
)

app = modal.App("snoutbook-guard-check")


@app.function(
    image=image,
    secrets=[modal.Secret.from_name("snoutbook-guard")],
    cpu=0.125,
    memory=256,
    timeout=120,
    retries=0,
)
def check() -> None:
    from spend_guard import check_before_deploy

    token_id = os.environ.get("MODAL_TOKEN_ID", "")
    token_secret = os.environ.get("MODAL_TOKEN_SECRET", "")
    if not (token_id and token_secret):
        raise RuntimeError("snoutbook-guard secret has no MODAL_TOKEN_ID / MODAL_TOKEN_SECRET")
    client = modal.Client.from_credentials(token_id, token_secret)

    def read_summary() -> Any:
        return modal.Workspace.from_context(client=client).billing.summary()

    check_before_deploy(read_summary, STOP_AT_USD)


@app.local_entrypoint()
def main() -> None:
    check.remote()  # raises (and `modal run` exits non-zero) if the check fails
