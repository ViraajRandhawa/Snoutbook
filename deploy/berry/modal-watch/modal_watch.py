#!/usr/bin/env python3
"""Tell Vortex's phone when Modal's spend guard has stopped snoutbook-ai (sb34, ADR-0053).

snoutbook-ai is berry's fallback. Its `spend_guard` stops it once the workspace's
month reaches $27 and emails; this puts the same news on Vortex's phone with
vping, from berry, so the ntfy topic never leaves berry. One question a month at
most (a marker file); the marker goes once the app is deployed again.
Runs hourly as vortex (his Modal token in ~/.modal.toml): snoutbook-modal-watch.timer.
"""

from __future__ import annotations

import json
import os
import pathlib
import subprocess
import time

APP = "snoutbook-ai"
MODAL = os.environ.get("MODAL_BIN", "/srv/docker/ops/subfix/venv/bin/modal")
VPING = pathlib.Path.home() / "agent-teams/bin/vping"
STATE = pathlib.Path.home() / ".local/state/snoutbook-modal-watch"


def is_down(apps: list[dict]) -> bool | None:
    """True when no snoutbook-ai is deployed, None when the list says nothing."""
    if not apps:
        return None
    return not any(a.get("description") == APP and a.get("state") == "deployed" for a in apps)


def main() -> int:
    out = subprocess.run(
        [MODAL, "app", "list", "--json"], capture_output=True, text=True, timeout=120, check=True
    ).stdout
    down = is_down(json.loads(out))
    marker = STATE / f"pinged-{time.strftime('%Y-%m')}"
    if down is None:
        return 1
    if not down:
        for old in STATE.glob("pinged-*"):
            old.unlink()
        return 0
    if marker.exists():
        return 0
    subprocess.run(
        [
            str(VPING),
            "question",
            "Snoutbook: the Modal fallback is stopped",
            "The spend guard stopped snoutbook-ai (workspace month at $27, or billing unreadable). "
            "While berry is down the app cannot scan or take photos until it is redeployed "
            "(deploy/modal/DEPLOY.md).",
        ],
        check=True,
        timeout=60,
    )
    STATE.mkdir(parents=True, exist_ok=True)
    marker.touch()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
