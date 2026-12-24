#!/usr/bin/env python3
"""Hand Snoutbook's open database alerts to berry-alert, which tells Vortex's phone.

Every 5 minutes (snoutbook-ops-bridge.timer, a user unit) this asks the ops-alert
edge function for the open alerts and gives berry-alert the whole list
(`berry-alert sync`). berry-alert sends each one once, sends "fixed" when it is
gone from the list, and keeps its memory over a reboot. Crash reports and other
events without a state go to `berry-alert event`: one push per kind, and the next
only after 24 hours without a new one of that kind.

    snoutbook-db:now:<alert>    urgent
    snoutbook-db:you:<alert>    high
    snoutbook-db:fyi:<alert>    info, only in the daily digest
    snoutbook-event:<kind>      new crash reports, a storage warning
    snoutbook-bridge            this script gets no good answer

An alert that becomes urgent keeps its first key and gets the `now` one as well, or
berry-alert would say it is fixed. So "fixed" comes once for each of the two.

The bridge's own key can read alert titles and counts, nothing else (read_ops_open).
It is read from ~/.config/snoutbook-ops/bridge-key and never printed. No internet, a
timeout or a 5xx: exit 0 without a word and without touching any alert; after 3 hours
of that it raises snoutbook-bridge (held while berry itself is offline). A refused key
or an answer to a wrong request raises it at once, with exit 1 and one line in the
journal. The next good answer clears it.

Installing it: README.md, next to this file.

    ops_bridge.py          run once (what the timer does)
    ops_bridge.py --dry    print what berry-alert would get; send and record nothing
"""

from __future__ import annotations

import http.client
import json
import os
import pathlib
import re
import shlex
import subprocess
import sys
import time
import urllib.error
import urllib.request

E = os.environ.get
URL = E("OPS_BRIDGE_URL", "https://lyjpasohztmhrnvsmomr.supabase.co/functions/v1/ops-alert")
KEY_FILE = pathlib.Path(E("OPS_BRIDGE_KEY_FILE", pathlib.Path.home() / ".config/snoutbook-ops/bridge-key"))
STATE = pathlib.Path(E("OPS_BRIDGE_STATE", pathlib.Path.home() / ".local/state/snoutbook-ops-bridge/state.json"))
BERRY_ALERT = shlex.split(E("OPS_BRIDGE_BERRY_ALERT", "sudo -n /usr/local/bin/berry-alert"))
LEVEL = {"urgent": "now", "high": "you", "info": "fyi"}
QUIET_S = 3 * 3600  # without a good answer this long, say so
# berry's own watch tells these (snoutbook:ai, snoutbook:ai-public).
SKIP = ("berry:", "watch:down:ai")
EVENTS = {
    "app_error": "new crash reports from the app",
    "crash": "new crashes in Sentry",
    "storage": "photo storage is filling up",
    "uptime": "messages from the uptime monitor",
}


def plain(s: object, n: int = 200) -> str:
    """One line for the phone. The database has already taken addresses out; this does it again."""
    return re.sub(r"\S+@\S+", "<address>", re.sub(r"[\x00-\x1f\x7f\s]+", " ", str(s or ""))).strip()[:n]


def slug(s: object) -> str:
    return re.sub(r"[^a-z0-9:._-]+", "_", plain(s).lower())


def fetch(after: int | None) -> dict | None:
    """The answer, or None when there is none to trust now. PermissionError when the key is refused."""
    url = URL + "?source=bridge" + (f"&after={after}" if after is not None else "")
    headers = {"x-ops-key": KEY_FILE.read_text().strip(), "User-Agent": "snoutbook-ops-bridge"}
    try:
        with urllib.request.urlopen(urllib.request.Request(url, b"", headers), timeout=20) as r:
            d = json.loads(r.read(500_000))
    except urllib.error.HTTPError as e:
        if e.code < 500 and e.code not in (408, 429):
            raise PermissionError(f"ops-alert answered {e.code}") from None
        return None
    except (OSError, ValueError, http.client.HTTPException):  # offline, a timeout, a login page
        return None
    # An empty list clears every alert, so it must really be the function's answer.
    ok = (
        isinstance(d, dict)
        and isinstance(d.get("alerts"), list)
        and all(isinstance(a, dict) and a.get("key") for a in d["alerts"])
        and isinstance(d.get("events"), dict)
        and all(type(d.get(k)) is int for k in ("open", "last"))
    )
    return d if ok else None


def lines(d: dict, levels: dict[str, list[str]]) -> tuple[list[str], dict[str, list[str]]]:
    """berry-alert's list, and the levels each open alert has had."""
    out, now = [], {}
    for a in d["alerts"]:
        name = slug(a["key"])
        if name.startswith(SKIP):
            continue
        had = levels.get(name, [])
        level = LEVEL.get(a.get("severity"), "you")
        now[name] = had if level in had else [*had, level]
        out += [f"snoutbook-db:{v}:{name}\t{plain(a.get('title')) or name}" for v in now[name]]
    if d["open"] > len(d["alerts"]):
        out.append(f"snoutbook-db:you:more\t{d['open']} alerts are open, only the first {len(d['alerts'])} are sent")
    return out, now


def load() -> dict:
    try:
        s = json.loads(STATE.read_text())
        return {"after": s["after"], "levels": s["levels"], "bad": s.get("bad")}
    except (OSError, ValueError, KeyError, TypeError):
        return {"after": None, "levels": {}, "bad": None}  # the first run tells open alerts, not old events


def save(new: dict, old: dict) -> None:
    if new == old:  # the SD card: most runs change nothing
        return
    STATE.parent.mkdir(parents=True, exist_ok=True)
    tmp = STATE.with_suffix(".tmp")
    tmp.write_text(json.dumps(new))
    tmp.replace(STATE)


def tell(args: list[str], stdin: str = "") -> None:
    subprocess.run([*BERRY_ALERT, *args], input=stdin, text=True, check=True, timeout=30, stdout=subprocess.DEVNULL)


def no_answer(old: dict, refused: str) -> None:
    """Remember since when, and tell berry-alert when it is refused or has lasted. Raising it again is no new push."""
    bad = old["bad"] or time.time()
    save({**old, "bad": bad}, old)
    if refused or time.time() - bad >= QUIET_S:
        why = refused or f"no good answer since {time.strftime('%d %b %H:%M', time.localtime(bad))}"
        tell(["raise", "snoutbook-bridge", "--source", "snoutbook-bridge", "--msg", why])


def main(argv: list[str]) -> int:
    dry = argv == ["--dry"]
    if argv and not dry:
        print(__doc__)
        return 2
    old, refused, d = load(), "", None
    try:
        d = fetch(old["after"])
    except PermissionError as e:
        refused = str(e)
    except FileNotFoundError:
        refused = "its key file is missing"
    if refused:
        print(f"not read: {refused}", file=sys.stderr)
    if d is None:
        if dry:
            print("no good answer from ops-alert: no alert would change")
            return 1 if refused else 0
        try:
            no_answer(old, refused)
        except (OSError, subprocess.SubprocessError) as e:
            print(f"berry-alert: {type(e).__name__}", file=sys.stderr)
            return 1
        return 1 if refused else 0
    out, levels = lines(d, old["levels"])
    events = [(slug(k), f"{EVENTS.get(k, 'messages of kind ' + slug(k))} ({int(n)})") for k, n in d["events"].items()]
    if dry:
        print("\n".join(out + [f"event snoutbook-event:{k}\t{m}" for k, m in events]) or "nothing open")
        return 0
    try:
        tell(["sync", "snoutbook-db"], "".join(f"{x}\n" for x in out))
        for k, m in events:
            tell(["event", f"snoutbook-event:{k}", "--source", "snoutbook-event", "--msg", m])
        if old["bad"]:
            tell(["clear", "snoutbook-bridge"])
    except (OSError, subprocess.SubprocessError) as e:  # the state stays: the next run hands over the same
        print(f"berry-alert: {type(e).__name__}", file=sys.stderr)
        return 1
    save({"after": d["last"], "levels": levels, "bad": None}, old)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
