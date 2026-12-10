#!/usr/bin/env python3
"""Tell Vortex's phone when Modal's spend guard has stopped snoutbook-ai (sb34, ADR-0053).

snoutbook-ai is berry's fallback. Its `spend_guard` stops it once the workspace's
month reaches $27 and emails; this puts the same news on Vortex's phone with
vping, from berry, so the ntfy topic never leaves berry. One question per stop,
and at most one a month while it stays stopped (a marker file, removed once the
app is deployed again).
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


def is_down(apps: list[dict]) -> bool:
    """True when no snoutbook-ai is deployed. An empty list counts: stopped apps
    drop out of `modal app list` after a while (a failed login raises before this)."""
    return not any(a.get("description") == APP and a.get("state") == "deployed" for a in apps)


def main() -> int:
    out = subprocess.run(
        [MODAL, "app", "list", "--json"], capture_output=True, text=True, timeout=120, check=True
    ).stdout
    down = is_down(json.loads(out))
    marker = STATE / f"pinged-{time.strftime('%Y-%m')}"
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
