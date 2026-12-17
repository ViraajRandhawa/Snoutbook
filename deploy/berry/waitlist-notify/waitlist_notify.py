#!/usr/bin/env python3
"""Tell Vortex's phone about new Android beta sign-ups (sb41, 2026-12-17).

join_android_waitlist (20261217100000) writes one ops_alerts event of kind
'waitlist' per new address, with only the source in it. This reads the new ones
and sends one quiet ntfy notice (priority 2, no sound) to the topic vping uses:

    Snoutbook Android waitlist: new sign-up (from ig). 5 on the list.
    Snoutbook Android waitlist: 3 new sign-ups (2 from ig, 1 from direct). 8 on the list.

Each run (every minute) sends at most one notice, for what is new since the last.
Not through vping: its 12 a day would drop sign-ups on a busy day. Nothing is sent
23:00-08:00; the 08:00 run sends the night's sign-ups as one notice. The first run
after install starts from event 0, so the sign-ups before it arrive as one
catch-up notice. No email address is ever read: the event holds only the source,
and the list size is a count. The topic is read with sudo from
/etc/berry-ntfy-topic, as vping does, and never printed or stored.

Runs every minute as vortex: snoutbook-waitlist-notify.timer. Reads the service
key the AI container uses (/srv/appdata/snoutbook-ai/supabase/service-key) and
never prints it. State: ~/.local/state/snoutbook-waitlist-notify/state.json, the
last event id told and when, rewritten only after a notice.

    waitlist_notify.py          run once (what the timer does)
    waitlist_notify.py --dry    print what would be sent; send and record nothing
"""

from __future__ import annotations

import json
import os
import pathlib
import subprocess
import sys
import time
import urllib.request
from collections import Counter

URL = "https://lyjpasohztmhrnvsmomr.supabase.co/rest/v1"
KEY_FILE = pathlib.Path(
    os.environ.get("WAITLIST_KEY_FILE", "/srv/appdata/snoutbook-ai/supabase/service-key")
)
TOPIC_FILE = "/etc/berry-ntfy-topic"
STATE = pathlib.Path.home() / ".local/state/snoutbook-waitlist-notify/state.json"
QUIET = (23, 8)  # local hours: from 23:00 to 08:00 nothing is sent


def title(sources: list[str], total: int) -> str:
    """The notice. Sources come from the page's ?src= (a-z0-9_-, at most 20)."""
    head = "Snoutbook Android waitlist"
    if len(sources) == 1:
        return f"{head}: new sign-up (from {sources[0]}). {total} on the list."
    by = ", ".join(f"{n} from {s}" for s, n in sorted(Counter(sources).items(), key=lambda x: (-x[1], x[0])))
    return f"{head}: {len(sources)} new sign-ups ({by}). {total} on the list."


def due(now: float) -> bool:
    """May a notice go now? Not in quiet hours."""
    h = time.localtime(now).tm_hour
    return QUIET[1] <= h < QUIET[0]


def ntfy(text: str) -> None:
    topic = subprocess.run(
        ["sudo", "-n", "cat", TOPIC_FILE], capture_output=True, text=True, timeout=10
    ).stdout.strip()
    if not topic:
        raise RuntimeError("no ntfy topic readable")
    msg = {"topic": topic, "title": "Snoutbook waitlist", "message": text, "priority": 2, "tags": ["dog"]}
    req = urllib.request.Request("https://ntfy.sh/", data=json.dumps(msg).encode(), method="POST")
    urllib.request.urlopen(req, timeout=15).read()


def _get(path: str, key: str, count: bool = False) -> tuple[list, str]:
    req = urllib.request.Request(URL + path, headers={"apikey": key, "Authorization": f"Bearer {key}"})
    if count:
        req.add_header("Prefer", "count=exact")
        req.add_header("Range", "0-0")
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.loads(r.read() or b"[]"), r.headers.get("Content-Range", "")


def fetch(key: str, cursor: int) -> tuple[list[tuple[int, str]], int]:
    """New waitlist events after `cursor` as (id, source), and how many are on the list now."""
    rows, _ = _get(
        f"/ops_alerts?select=id,detail&kind=eq.waitlist&id=gt.{int(cursor)}&order=id&limit=1000", key
    )
    events = [(int(r["id"]), str((r.get("detail") or {}).get("source") or "direct")) for r in rows]
    if not events:
        return [], 0
    _, rng = _get("/android_waitlist?select=id", key, count=True)
    return events, int(rng.rsplit("/", 1)[-1])


def load() -> dict:
    try:
        return json.loads(STATE.read_text())
    except (OSError, ValueError):
        return {"cursor": 0, "last": 0}


def main(argv: list[str]) -> int:
    dry = argv == ["--dry"]
    if argv and not dry:
        print(__doc__)
        return 2
    state, now = load(), time.time()
    if not dry and not due(now):
        return 0
    events, total = fetch(KEY_FILE.read_text().strip(), state["cursor"])
    if not events:
        return 0
    text = title([s for _, s in events], total)
    if dry:
        print(f"would send (due now: {due(now)}): {text}")
        return 0
    try:
        ntfy(text)
    except Exception as e:  # ntfy down: keep the cursor, the next run's notice carries these
        print(f"not sent: {type(e).__name__}", file=sys.stderr)
        return 1
    state["cursor"], state["last"] = events[-1][0], now
    STATE.parent.mkdir(parents=True, exist_ok=True)
    tmp = STATE.with_suffix(".tmp")
    tmp.write_text(json.dumps(state))
    tmp.replace(STATE)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
