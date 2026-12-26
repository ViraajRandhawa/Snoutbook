"""Runs app/integration_test/main_paths_test.dart on a simulator, one app
launch per scenario, and does for it what a person holding the phone would:
take a picture, cut the signal, open the link in the mail, kill the app.

The test asks over HTTP on this machine (a simulator shares the Mac's
network). Nothing is retried: a scenario that fails is a failure.

Usage: run.py --boot [--device NAME]   (a fresh runner's first boot takes minutes)
       run.py --app Runner.app --state <stack dir> --out <dir> [--device NAME] [--only a,b]
"""

from __future__ import annotations

import argparse
import atexit
import html
import json
import os
import re
import signal
import socket
import subprocess
import sys
import threading
import time
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

BUNDLE = "com.snoutbook.app"
CONTROL, SUPABASE, AI = 8702, 8700, 8701  # the ports the app is built with (ios-sim.yml)
# In order. The second name is what runs after the first one kills the app.
SCENARIOS: list[tuple[str, ...]] = [
    ("first_run",),
    ("stays_signed_in", "stays_signed_in_after"),
    ("scan_new_dog",),
    ("scan_pick",),
    ("own_dog",),
    ("killed_adding", "killed_adding_after"),
    ("no_signal", "no_signal_after"),
    ("old_state",),
    ("delete_account",),
]
START = 90  # seconds until the test inside the app asks what to do
CRASH = 240  # seconds for macOS to write a crash report
TIMEOUT = 150  # seconds for one launch; the slowest is well under half of it


def sim(*args: str, check: bool = True, timeout: int = 60) -> str:
    r = subprocess.run(["xcrun", "simctl", *args], capture_output=True, text=True, timeout=timeout)
    if check and r.returncode:
        raise RuntimeError(f"simctl {' '.join(args[:3])}: {r.stderr.strip()[:400]}")
    return r.stdout


def device(name: str) -> str:
    runtimes = json.loads(sim("list", "devices", "available", "-j", timeout=180))["devices"]
    found = [(rt, d) for rt, ds in runtimes.items() if ".iOS-" in rt for d in ds if d["name"] == name]
    if not found:
        raise SystemExit(f"::error::no simulator called {name!r} on this runner")
    rt, d = max(found, key=lambda x: [int(n) for n in re.findall(r"\d+", x[0].split("iOS-")[1])])
    print(f"run: {name}, {rt.rsplit('.', 1)[1]}", flush=True)
    return d["udid"]


def boot(udid: str) -> None:
    started = time.time()
    # The on-screen keyboard, as on a phone, not the Mac's.
    subprocess.run(["defaults", "write", "com.apple.iphonesimulator", "ConnectHardwareKeyboard", "-bool", "false"])
    sim("boot", udid, check=False, timeout=180)
    sim("bootstatus", udid, "-b", timeout=900)
    print(f"run: system up after {time.time() - started:.0f} s", flush=True)
    sim("status_bar", udid, "override", "--time", "9:41", "--batteryState", "charged",
        "--batteryLevel", "100", "--wifiBars", "3", timeout=300)
    sim("location", udid, "set", "28.6293,77.2335", timeout=300)
    print(f"run: booted after {time.time() - started:.0f} s", flush=True)


class Wire:
    """A port the app talks to. `up` passes bytes on; `off` refuses, like no
    signal; `silent` takes the request and never answers, like a dead one."""

    def __init__(self, port: int, target: int) -> None:
        self.port, self.target, self.mode = port, target, "off"
        self.lock, self.socks = threading.Lock(), set()
        self.server: socket.socket | None = None
        self.accepting: threading.Thread | None = None
        self.set("up")

    def set(self, mode: str) -> None:
        if mode == "off" and self.accepting is not None:
            # A listener stays open while a thread waits in accept(), so the
            # thread goes first: when this returns, the port refuses.
            self.mode = "off"
            self.accepting.join()
            self.accepting = self.server = None
        with self.lock:
            self.mode = mode
            if mode != "up":
                for s in list(self.socks):
                    try:
                        s.shutdown(socket.SHUT_RDWR)
                    except OSError:
                        pass
                self.socks.clear()
            if mode != "off" and self.server is None:
                s = socket.socket()
                s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                s.bind(("127.0.0.1", self.port))
                s.listen(64)
                s.settimeout(0.05)
                self.server = s
                self.accepting = threading.Thread(target=self._accept, args=(s,), daemon=True)
                self.accepting.start()

    def _accept(self, server: socket.socket) -> None:
        while self.mode != "off":
            try:
                client, _ = server.accept()
            except TimeoutError:
                continue
            client.settimeout(None)
            with self.lock:
                self.socks.add(client)
                silent = self.mode == "silent"
            if silent:
                continue  # held open, never read
            try:
                up = socket.create_connection(("127.0.0.1", self.target), timeout=10)
                up.settimeout(None)
            except OSError:
                client.close()
                continue
            with self.lock:
                self.socks.add(up)
            threading.Thread(target=self._talk, args=(client, up), daemon=True).start()
        server.close()

    def _talk(self, client: socket.socket, up: socket.socket) -> None:
        """Passes bytes both ways, and says so when the service hung up on a
        request without an answer, also one that was sent just as it did."""
        asked, hung_up, once = threading.Event(), threading.Event(), threading.Lock()

        def lost() -> None:
            if self.mode == "up" and once.acquire(blocking=False):
                print(f"run: port {self.target} hung up on a request without an answer", flush=True)

        def answers() -> None:
            try:
                while data := up.recv(65536):
                    asked.clear()
                    client.sendall(data)
            except OSError:
                pass
            hung_up.set()
            if asked.is_set():
                lost()
            # The app hears the end now, and is heard out below: it may be
            # sending at this very moment.
            try:
                client.shutdown(socket.SHUT_WR)
            except OSError:
                pass

        threading.Thread(target=answers, daemon=True).start()
        try:
            while data := client.recv(65536):
                asked.set()
                if hung_up.is_set():
                    lost()
                    break
                try:
                    up.sendall(data)
                except OSError:
                    lost()
                    break
        except OSError:
            pass
        asked.clear()  # the app left first
        for s in (client, up):
            try:
                s.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
            with self.lock:
                self.socks.discard(s)
            s.close()


class Run:
    def __init__(self, args: argparse.Namespace) -> None:
        self.out = Path(args.out).resolve()
        self.out.mkdir(parents=True, exist_ok=True)
        self.app, self.env = args.app, {}
        for line in Path(args.state, "env.sh").read_text().splitlines():
            k, _, v = line.removeprefix("export ").partition("=")
            self.env[k] = v.strip("'")
        self.world = json.loads(Path(args.state, "world.json").read_text())
        port = lambda url: urllib.parse.urlparse(url).port  # noqa: E731
        self.wires = {
            "supabase": Wire(SUPABASE, port(self.env["SIM_API_URL"])),
            "ai": Wire(AI, port(self.env["SIM_AI_URL"])),
        }
        self.udid = device(args.device)
        self.scenario, self.shots, self.number = "", 0, 0
        self.answer: dict | None = None
        self.killed = threading.Event()
        self.done = threading.Event()
        self.pid = 0

    # ---- the phone

    def install(self) -> None:
        sim("terminate", self.udid, BUNDLE, check=False)
        sim("uninstall", self.udid, BUNDLE, check=False)
        sim("keychain", self.udid, "reset")
        sim("install", self.udid, self.app, timeout=180)
        # Asking for these is Apple's dialog, which a Flutter test can't tap.
        for what in ("location", "photos"):
            sim("privacy", self.udid, "grant", what, BUNDLE)

    def launch(self, scenario: str) -> dict:
        self.scenario, self.shots, self.answer, self.asked = scenario, 0, None, False
        self.in_pictures, self.picture_since = 0.0, None  # not the app's time
        self.killed.clear()
        self.done.clear()
        log = self.out / f"{self.number:02}-{scenario}.log"
        started = time.time()
        said = sim("launch", "--terminate-running-process", f"--stdout={log}", f"--stderr={log}", self.udid, BUNDLE)
        self.pid = int(said.rsplit(":", 1)[1])
        while not self.done.wait(0.25):
            if self.killed.is_set():
                return {"ok": True, "seconds": time.time() - started}
            alive = self._alive()
            if not alive and self.killed.wait(2):
                continue  # /kill says so a moment after it did it
            now, since = time.time(), self.picture_since
            took = now - started - self.in_pictures - (now - since if since else 0)
            late = alive and took > (TIMEOUT if self.asked else START)
            if late or not alive:
                self.picture("stuck" if late else "app-gone")
                why = ("the app stopped by itself (a crash)" if not late else f"no end in {TIMEOUT} s"
                       if self.asked else f"the test in the app did not start in {START} s")
                if not late:
                    self.crash_report(started)
                return {"ok": False, "error": why, "seconds": time.time() - started}
        return {**(self.answer or {}), "seconds": time.time() - started}

    def listen(self) -> None:
        """Keeps what the app prints: on iOS that goes to the phone's log, not
        to stdout, and so does an error nobody caught."""
        self.phone_log = self.out / "phone.log"
        log = subprocess.Popen(
            ["xcrun", "simctl", "spawn", self.udid, "log", "stream", "--style", "compact", "--predicate",
             'processImagePath ENDSWITH "/Runner" AND senderImagePath ENDSWITH "/Flutter"'],
            stdout=self.phone_log.open("w"), stderr=subprocess.STDOUT)
        atexit.register(log.kill)
        end = time.time() + 30
        while not self.phone_log.stat().st_size:  # its header line: it listens
            if time.time() > end:
                raise SystemExit("::error::the phone's log did not open in 30 s")
            time.sleep(0.2)

    def uncaught(self) -> str:
        """Errors of this launch that nobody caught. The app's main() catches
        and only prints them, so the test inside can't see them."""
        ended, end = self.killed.is_set() or self.done.is_set(), time.time() + 20
        while True:  # the log comes a moment later than the test's last word
            log = self.phone_log.read_text(errors="replace").splitlines()
            said = [s for s in log if f"Runner[{self.pid}:" in s]
            if not ended or any("the end: /" in s for s in said):
                return "\n".join(s for s in said if re.search(r"uncaught|Unhandled Exception", s))
            if time.time() > end:
                return "unknown: the phone's log has no end of this launch"
            time.sleep(0.2)

    def crash_report(self, since: float) -> None:
        """Waits until macOS has written it, up to 4 minutes: that keeps the
        whole Mac busy, and the next launch would fail for it (run 51849521339)."""
        folder, end = Path.home() / "Library/Logs/DiagnosticReports", time.time() + CRASH
        while not any(f.stat().st_mtime >= since for f in folder.glob("Runner-*.ips")):
            if time.time() > end:
                return print("run: no crash report", flush=True)
            time.sleep(1)

    def _alive(self) -> bool:
        try:
            os.kill(self.pid, 0)
            return True
        except OSError:
            return False

    def picture(self, name: str) -> None:
        self.shots += 1
        safe, started = re.sub(r"[^A-Za-z0-9_-]", "-", name), time.time()
        self.picture_since = started
        try:
            sim("io", self.udid, "screenshot", "--type=png",
                str(self.out / f"{self.number:02}-{self.scenario}-{self.shots:02}-{safe}.png"), timeout=120)
        finally:  # in this order: counted twice for a moment, never not at all
            self.in_pictures += (took := time.time() - started)
            self.picture_since = None
        if took > 10:
            print(f"run: the picture {safe} took {took:.0f} s", flush=True)

    # ---- what the test may ask for

    def ask(self, path: str, q: dict) -> object:
        if path == "/scenario":
            self.asked = True
            return {"name": self.scenario, **self.world}
        if path == "/shot":
            return self.picture(q["name"])
        if path == "/net":
            for name in q.get("which") or self.wires:
                self.wires[name].set(q["mode"])
            return None
        if path == "/mail":
            return {"link": self.mail(q["to"])}
        if path == "/kill":
            # As a person swiping the app away, or iOS taking its memory:
            # no warning, nothing saved on the way out.
            os.kill(self.pid, signal.SIGKILL)
            self.killed.set()
            return None
        if path == "/sql":
            import psycopg  # the stack's venv has it; --boot runs without

            with psycopg.connect(self.env["SIM_DB_URL"], autocommit=True) as db:
                cur = db.execute(q["q"], q.get("args") or None)
                names = [c.name for c in cur.description or []]
                return {"rows": [dict(zip(names, r, strict=True)) for r in cur.fetchall()] if names else []}
        if path == "/done":
            self.answer = q
            self.done.set()
            return None
        raise KeyError(path)

    def mail(self, to: str) -> str:
        """The app link behind the button of the newest mail to [to], as
        site/account-link.js builds it on a phone."""
        base, end = self.env["SIM_MAILPIT_URL"], time.time() + 20
        while time.time() < end:
            url = f"{base}/api/v1/search?query={urllib.parse.quote('to:' + to)}"
            found = json.load(urllib.request.urlopen(url, timeout=5))["messages"]
            if found:
                body = json.load(urllib.request.urlopen(f"{base}/api/v1/message/{found[0]['ID']}", timeout=5))["HTML"]
                m = re.search(r'href="[^"]*/account-link#([^"]+)"', body)
                if not m:
                    raise RuntimeError("the mail has no account link")
                return "com.snoutbook.app://login-callback#" + html.unescape(m.group(1))
            time.sleep(0.3)
        raise RuntimeError(f"no mail to {to} in 20 s")


def serve(run: Run) -> None:
    class Handler(BaseHTTPRequestHandler):
        def do_POST(self) -> None:  # noqa: N802
            try:
                q = json.loads(self.rfile.read(int(self.headers["content-length"])))
                code, out = 200, run.ask(self.path, q)
            except Exception as e:  # noqa: BLE001 — told to the test, which fails with it
                code, out = 500, {"error": f"{type(e).__name__}: {e}"}
            data = json.dumps(out, default=str).encode()
            try:
                self.send_response(code)
                self.send_header("content-length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
            except OSError:
                pass  # the app was killed: it asked for it

        def log_message(self, *_: object) -> None:
            pass

    threading.Thread(target=ThreadingHTTPServer(("127.0.0.1", CONTROL), Handler).serve_forever, daemon=True).start()


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--boot", action="store_true")
    for name in ("--app", "--state", "--out"):
        p.add_argument(name, default="")
    p.add_argument("--device", default="iPhone 17")
    p.add_argument("--only", default="")
    args = p.parse_args()
    if args.boot:
        return boot(device(args.device))
    only = [s for s in args.only.split(",") if s]
    todo = [s for s in SCENARIOS if not only or s[0] in only]
    if only and len(todo) != len(set(only)):
        raise SystemExit(f"::error::--only names something that isn't a scenario: {args.only}")
    run = Run(args)
    serve(run)
    boot(run.udid)
    run.listen()
    lines, failed = ["| Scenario | Result | Seconds |", "|---|---|---|"], 0
    for scenario in todo:
        for wire in run.wires.values():
            wire.set("up")
        run.install()
        for part in scenario:
            run.number += 1
            try:
                r = run.launch(part)
                if lost := run.uncaught():
                    r = {**r, "ok": False, "error": f"{r.get('error') or 'the path worked, but'}\nnobody caught: {lost}"}
            except Exception as e:  # noqa: BLE001
                r = {"ok": False, "error": f"{type(e).__name__}: {e}", "seconds": 0}
            ok = r.get("ok") is True
            failed += not ok
            print(f"run: {part}: {'ok' if ok else 'FAILED'} in {r['seconds']:.0f} s", flush=True)
            if not ok:
                print(f"::error title={part}::{str(r.get('error'))[:1500]}".replace("\n", "%0A"), flush=True)
            why = "" if ok else ": " + html.escape(str(r.get("error"))[:300]).replace("\n", " ").replace("|", "/")
            lines.append(f"| {part} | {'ok' if ok else '**failed**' + why} | {r['seconds']:.0f} |")
            if not ok:
                break  # its second half starts from what the first one left
    text = f"### iPhone simulator: {args.device}\n\n" + "\n".join(lines) + "\n"
    (run.out / "summary.md").write_text(text)
    if target := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(target, "a") as f:
            f.write(text)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
