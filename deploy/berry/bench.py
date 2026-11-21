"""Measurements for ADR-0032: Pi vs Modal scan latency, interleaved.

Stdlib only, so it runs on berry's system python. Every scan is sent with
source=gallery, which earns no meet, so the bench writes nothing to Firestore.

    python3 deploy/berry/bench.py latency --pi http://127.0.0.1:8095 \
        --modal https://<modal-url> --token-file <file> --images <dir> --n 20
    python3 deploy/berry/bench.py burst --pi http://127.0.0.1:8095 \
        --token-file <file> --images <dir> --concurrency 3 --seconds 120

Rounds alternate the order (Pi first, then Modal first) so neither side always
gets the warm network path. Results go under /srv/backups/tmp-test, never /tmp.
"""

from __future__ import annotations

import argparse
import json
import statistics
import threading
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path

OUT = Path("/srv/backups/tmp-test/snoutbook-ai")


def _multipart(image: bytes) -> tuple[bytes, str]:
    b = uuid.uuid4().hex
    body = (
        f"--{b}\r\nContent-Disposition: form-data; name=\"source\"\r\n\r\ngallery\r\n"
        f"--{b}\r\nContent-Disposition: form-data; name=\"image\"; filename=\"q.jpg\"\r\n"
        "Content-Type: image/jpeg\r\n\r\n"
    ).encode() + image + f"\r\n--{b}--\r\n".encode()
    return body, f"multipart/form-data; boundary={b}"


def scan(base: str, token: str, image: bytes, timeout: float = 60) -> dict:
    body, ctype = _multipart(image)
    req = urllib.request.Request(base.rstrip("/") + "/v1/analyze", data=body, method="POST")
    req.add_header("Content-Type", ctype)
    req.add_header("Authorization", "Bearer " + token)
    t0 = time.monotonic()
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            r.read()
            status = r.status
    except urllib.error.HTTPError as e:
        status = e.code
    except Exception as e:  # timeout, refused
        status = type(e).__name__
    return {"ms": round((time.monotonic() - t0) * 1000), "status": status, "t": time.time()}


def pct(xs: list[int], p: float) -> int | None:
    if not xs:
        return None
    xs = sorted(xs)
    return xs[min(len(xs) - 1, round(p / 100 * (len(xs) - 1)))]


def summary(rows: list[dict]) -> dict:
    ok = [r["ms"] for r in rows if r["status"] == 200]
    return {"n": len(rows), "ok": len(ok), "p50": pct(ok, 50), "p95": pct(ok, 95),
            "mean": round(statistics.mean(ok)) if ok else None,
            "statuses": sorted({str(r["status"]) for r in rows})}


def images(d: str) -> list[bytes]:
    files = sorted(p for p in Path(d).iterdir() if p.suffix.lower() in {".jpg", ".jpeg"})
    if not files:
        raise SystemExit(f"no .jpg in {d}")
    return [p.read_bytes() for p in files]


def latency(a: argparse.Namespace) -> dict:
    token, imgs = Path(a.token_file).read_text().strip(), images(a.images)
    res: dict[str, list[dict]] = {"pi": [], "modal": []}
    for i in range(a.n):
        img = imgs[i % len(imgs)]
        order = ["pi", "modal"] if i % 2 == 0 else ["modal", "pi"]
        for side in order:
            res[side].append(scan(getattr(a, side), token, img))
        time.sleep(a.gap)
    return {"pi": summary(res["pi"]), "modal": summary(res["modal"]), "raw": res}


def burst(a: argparse.Namespace) -> dict:
    token, imgs = Path(a.token_file).read_text().strip(), images(a.images)
    rows: list[dict] = []
    end = time.monotonic() + a.seconds
    lock = threading.Lock()

    def worker(k: int) -> None:
        i = k
        while time.monotonic() < end:
            r = scan(a.pi, token, imgs[i % len(imgs)])
            with lock:
                rows.append(r)
            i += a.concurrency
            if r["status"] in (429, 503):
                time.sleep(1)  # the app backs off; don't spin on a shedding or rate-limited Pi

    ts = [threading.Thread(target=worker, args=(k,)) for k in range(a.concurrency)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    return {"summary": summary(rows), "shed": sum(r["status"] == 503 for r in rows), "raw": rows}


def main() -> None:
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name in ("latency", "burst"):
        s = sub.add_parser(name)
        s.add_argument("--pi", required=True)
        s.add_argument("--token-file", required=True)
        s.add_argument("--images", required=True)
        s.add_argument("--label", default="")
    sub.choices["latency"].add_argument("--modal", required=True)
    sub.choices["latency"].add_argument("--n", type=int, default=20)
    sub.choices["latency"].add_argument("--gap", type=float, default=2.0)
    sub.choices["burst"].add_argument("--concurrency", type=int, default=3)
    sub.choices["burst"].add_argument("--seconds", type=int, default=120)
    a = ap.parse_args()
    out = latency(a) if a.cmd == "latency" else burst(a)
    OUT.mkdir(parents=True, exist_ok=True)
    f = OUT / f"{a.cmd}-{a.label or time.strftime('%Y%m%d-%H%M%S')}.json"
    f.write_text(json.dumps(out, indent=1))
    print(json.dumps({k: v for k, v in out.items() if k != "raw"}, indent=1), "\n->", f)


if __name__ == "__main__":
    main()
