"""Sample the live Minecraft server's tick health once every --every seconds.

Sends Paper's read-only `mspt` and `tps` console commands through the local
Wings API (the same path mc-updater uses) and reads the answers back from the
console log. Needs root for the Wings token: `sudo python3 mc_tps.py ...`.
Also records the load average and MemAvailable with each sample.

    sudo python3 deploy/berry/mc_tps.py --seconds 300 --label burst1
"""

from __future__ import annotations

import argparse
import json
import re
import time
import urllib.request
from pathlib import Path

CONF = json.loads(Path("/srv/docker/ops/mc-updater/config.json").read_text())
OUT = Path("/srv/backups/tmp-test/snoutbook-ai")
TOKEN = next(
    line.split(":", 1)[1].strip()
    for line in open(CONF["wings_config"])
    if line.startswith("token:")
)
BASE = CONF["wings_url"].rstrip("/") + f"/api/servers/{CONF['server_uuid']}"
NUM = r"[\d.]+"


def _req(method: str, path: str, body: dict | None = None) -> dict:
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(BASE + path, data=data, method=method)
    req.add_header("Authorization", "Bearer " + TOKEN)
    req.add_header("Accept", "application/json")
    if data:
        req.add_header("Content-Type", "application/json")
    with urllib.request.urlopen(req, timeout=20) as r:
        raw = r.read()
        return json.loads(raw) if raw else {}


def _strip(s: str) -> str:
    s = re.sub(r"\x1b\[[0-9;]*m|§.", "", s)
    return s.split("]: ", 1)[-1]  # drop the "[hh:mm:ss INFO]: " prefix


def sample() -> dict:
    _req("POST", "/commands", {"commands": ["mspt", "tps"]})
    time.sleep(1.5)
    lines = [_strip(x) for x in _req("GET", "/logs?size=40").get("data", [])]
    s: dict = {"t": time.time(), "load1": float(open("/proc/loadavg").read().split()[0])}
    s["avail_mb"] = next(
        int(x.split()[1]) // 1024 for x in open("/proc/meminfo") if x.startswith("MemAvailable")
    )
    for kind in ("cpu", "memory"):
        line = open(f"/proc/pressure/{kind}").readline()  # "some avg10=..."
        s[f"{kind}_psi10"] = float(line.split("avg10=")[1].split()[0])
    for i in range(len(lines) - 1, -1, -1):
        if "TPS from last" in lines[i] and "tps" not in s:
            v = re.findall(NUM, lines[i].split(":", 1)[-1].split("from last")[-1].split(":")[-1])
            s["tps"] = [float(x) for x in v[-3:]]
        if "tick times" in lines[i].lower() and "mspt" not in s and i + 1 < len(lines):
            # next line: "◴ avg/min/max, avg/min/max, avg/min/max" for 5s, 10s, 1m
            s["mspt_5s_10s_1m"] = [float(x) for x in re.findall(NUM, lines[i + 1])[:9]]
    return s


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seconds", type=int, default=300)
    ap.add_argument("--every", type=int, default=10)
    ap.add_argument("--label", default=time.strftime("%Y%m%d-%H%M%S"))
    a = ap.parse_args()
    rows, end = [], time.monotonic() + a.seconds
    while time.monotonic() < end:
        try:
            rows.append(sample())
        except Exception as e:
            rows.append({"t": time.time(), "error": repr(e)})
        time.sleep(max(0, a.every - 1.5))
    OUT.mkdir(parents=True, exist_ok=True)
    f = OUT / f"tps-{a.label}.json"
    f.write_text(json.dumps(rows, indent=1))
    print(json.dumps(rows[-1]), "\n->", f)


if __name__ == "__main__":
    main()
