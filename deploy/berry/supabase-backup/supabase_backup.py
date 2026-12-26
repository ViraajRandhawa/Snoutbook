#!/usr/bin/env python3
"""Copy the Supabase database and its photo files to this machine.

  supabase_backup.py nightly  one new copy (database, row counts, new photo files), then
                              delete what is older than KEEP_DAYS
  supabase_backup.py once     the same, but nothing is deleted (RESTORE.md)
  supabase_backup.py offsite  the newest good copy to Google Drive, locked with the public key in
                              RECIPIENT first; nothing without that file
  supabase_backup.py job      both, without a new copy if there is one of the last hours
                              (snoutbook-backup.service)
  supabase_backup.py watch    list the ids that exist now, and tell berry-alert when the newest good
                              copy is older than ALERT_HOURS (snoutbook-backup-watch.timer)

Read-only toward the project. Everything lands in DEST (mode 700, files 600):

  DEST/db/<UTC stamp>/db.dump       pg_dump -Fc of the schemas in SCHEMAS
  DEST/db/<UTC stamp>/counts.tsv    rows per table, counted in the same snapshot
  DEST/db/<UTC stamp>/photos.jsonl  storage.objects in that snapshot
  DEST/db/<UTC stamp>/cron.jsonl    the scheduled jobs (pg_cron is not in the dump)
  DEST/db/<UTC stamp>/meta.json     written last: a copy without it is not a good one
  DEST/photos/<object id>.<version> the files, shared by all copies
  DEST/ids/<UTC stamp>.json         which accounts, dogs and photos existed from then on; a new
                                    file only when that changed. For a restore: whatever the
                                    last list from BEFORE the trouble lacks was deleted by its
                                    owner and must be deleted again. Never use a later list.

  DEST/offsite.json                 the newest copy seen on Drive with the right checksum

On Drive each file is one whole copy (tar, then age), named by its date and nothing
else. berry holds only the key that locks: what opens it is kept off berry (README.md).

A copy is good only when every table in the dump holds as many rows as the
project had in that snapshot, and every photo file has its recorded size and
checksum. The password and the key are read from files here; they are never
printed, never an argument, and never in a container's settings.

Live sign-in sessions are left out (NO_DATA): people can sign in again. The copy still
holds addresses and password hashes, so treat it like the database itself.
"""

from __future__ import annotations

import concurrent.futures
import contextlib
import datetime
import fcntl
import hashlib
import http.client
import json
import os
import pathlib
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from collections.abc import Iterator

SECRETS = pathlib.Path(os.environ.get("BACKUP_SECRETS", "/srv/appdata/snoutbook-ai/supabase"))
DEST = pathlib.Path(os.environ.get("BACKUP_DEST", "/srv/backups/snoutbook/supabase"))
URL_ENV_FILE = pathlib.Path(os.environ.get("BACKUP_URL_ENV", "/srv/docker/.env"))
IMAGE = os.environ.get("BACKUP_IMAGE", "postgres:17-alpine")
SCHEMAS = ("public", "auth", "storage", "supabase_migrations")
NO_DATA = (
    "auth.sessions",
    "auth.refresh_tokens",
    "auth.mfa_amr_claims",
    "auth.one_time_tokens",
    "auth.flow_state",
)
BERRY_ALERT = shlex.split(os.environ.get("BACKUP_BERRY_ALERT", "sudo -n /usr/local/bin/berry-alert"))
RECIPIENT = pathlib.Path(os.environ.get("BACKUP_RECIPIENT", "/srv/backups/snoutbook/drive-recipient.txt"))
# Nothing but this job writes or deletes here. It lies next to berry's own backups, outside
# streamvault, which is all that the media jobs and Jellyfin look at.
DRIVE = os.environ.get("BACKUP_DRIVE", "gdrive:berry-backups/snoutbook")
RCLONE = shlex.split(os.environ.get(
    "BACKUP_RCLONE", "sudo -n /usr/local/bin/rclone --config /home/vortex/.config/rclone/rclone.conf"
    " --cache-dir /srv/backups/snoutbook/.rclone-cache --timeout 60s --contimeout 15s --low-level-retries 3"))
NETWORK = "bridge"  # the rehearsal has its own, without a way out
PART = "uploading"  # becomes the date once its checksum is right
FRESH_HOURS = 6
DATE = re.compile(r"\d{4}-\d\d-\d\d")
# 13, not 14: the job runs once a night, so what was deleted live is gone here by day 14.
KEEP_DAYS = 13
ALERT_HOURS = 36
GONE_OK = 5  # photos deleted between the snapshot and the download

SQL = r"""
\set ON_ERROR_STOP on
\pset format unaligned
\pset tuples_only on
\pset fieldsep '\t'
\set QUIET on
begin isolation level repeatable read read only;
select pg_export_snapshot() as snap \gset
\setenv SNAP :snap
\o /out/counts.tsv
select format('select %L, count(*) from %I.%I', n.nspname || '.' || c.relname, n.nspname, c.relname)
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
 where n.nspname in (@SCHEMAS@) and c.relkind = 'r' order by 1 \gexec
\o /out/photos.jsonl
select json_build_object('id', id, 'version', version, 'bucket', bucket_id, 'name', name,
                         'size', metadata -> 'size', 'etag', metadata ->> 'eTag', 'owner', owner_id,
                         'type', metadata ->> 'mimetype', 'cache', metadata ->> 'cacheControl')
  from storage.objects order by id;
\o /out/cron.jsonl
select json_build_object('name', jobname, 'schedule', schedule, 'command', command, 'active', active)
  from cron.job order by jobname;
\o
\! pg_dump --snapshot="$SNAP" -Fc @ARGS@ -f /out/db.dump && touch /out/dumped
commit;
"""


def say(*a: object) -> None:
    print(time.strftime("%H:%M:%S"), *a, flush=True)


def docker(work: pathlib.Path, *cmd: str, name: str = "", conf: pathlib.Path | None = None, net: bool = False) -> list[str]:
    # --init and the group kill: without them a stopped job leaves pg_dump running.
    a = ["docker", "run", "--rm", "-i", "--init", "-e", "TINI_KILL_PROCESS_GROUP=1",
         "--user", f"{os.getuid()}:{os.getgid()}", "--cap-drop=ALL",
         "--memory=512m", "--tmpfs", "/tmp", "-v", f"{work}:/out"]
    if name:
        a += ["--name", name]
    a += [f"--network={NETWORK}" if net else "--network=none"]
    if conf:
        a += ["-v", f"{conf}:/conf:ro", "-e", "PGSERVICEFILE=/conf/service", "-e", "PGSERVICE=live"]
    return [*a, IMAGE, *cmd]


def write_service(conf: pathlib.Path, db_url: str) -> None:
    u = urllib.parse.urlsplit(db_url.strip())
    service = {
        "host": u.hostname, "port": u.port or 5432, "user": urllib.parse.unquote(u.username or ""),
        "password": urllib.parse.unquote(u.password or ""), "dbname": u.path.lstrip("/") or "postgres",
        "sslmode": "disable" if u.query == "sslmode=disable" else "require",  # only the rehearsal's own Postgres
        "connect_timeout": 15,
    }
    (conf / "service").write_text("[live]\n" + "".join(f"{k}={v}\n" for k, v in service.items()))


def live_sql(work: pathlib.Path, sql: str, name: str, seconds: int) -> None:
    """Run ``sql`` on the project in a container that sees ``work`` as /out."""
    # The run folder is memory, not the SD card, and only this user can read it.
    run = os.environ.get("RUNTIME_DIRECTORY") or f"/run/user/{os.getuid()}"
    with tempfile.TemporaryDirectory(dir=run) as d:
        conf = pathlib.Path(d)
        write_service(conf, (SECRETS / "db-url").read_text())
        gone = ["docker", "rm", "-f", name]
        subprocess.run(gone, check=False, capture_output=True, timeout=60)  # a leftover
        try:
            subprocess.run(docker(work, "sh", "-c", "umask 077; exec psql -X -q -f -", name=name, conf=conf, net=True),
                           input=sql.encode(), check=True, timeout=seconds)
        finally:
            subprocess.run(gone, check=False, capture_output=True, timeout=60)


def dump_db(work: pathlib.Path) -> None:
    args = " ".join([*(f"-n {s}" for s in SCHEMAS), *(f"--exclude-table-data={t}" for t in NO_DATA)])
    live_sql(work, SQL.replace("@SCHEMAS@", ", ".join(f"'{s}'" for s in SCHEMAS)).replace("@ARGS@", args),
             "snoutbook-backup-dump", 45 * 60)
    if not (work / "dumped").exists():
        raise SystemExit("pg_dump failed")
    (work / "dumped").unlink()


def rows_in_dump(work: pathlib.Path) -> dict[str, int]:
    """Rows per table as the file itself holds them (one line each in COPY text)."""
    out: dict[str, int] = {}
    p = subprocess.Popen(docker(work, "pg_restore", "--data-only", "-f", "-", "/out/db.dump"),
                         stdout=subprocess.PIPE)
    table = None
    for line in p.stdout:  # type: ignore[union-attr]
        if table is None:
            m = re.match(rb"COPY (\S+) \(.*\) FROM stdin;$", line.rstrip(b"\n"))
            if m:
                table = m[1].decode().replace('"', "")
                out[table] = 0
        elif line == b"\\.\n":
            table = None
        else:
            out[table] += 1
    if p.wait() != 0:
        raise SystemExit("the dump can't be read back")
    return out


def photo_file(o: dict) -> pathlib.Path:
    # Object names are chosen by users; ids and versions are ours, so no path tricks.
    name = f"{o['id']}.{o['version'] or 'none'}"
    if not re.fullmatch(r"[0-9a-f-]{36}\.[0-9a-zA-Z-]{1,64}", name):
        raise SystemExit("unexpected object id")
    return DEST / "photos" / name


def sound(o: dict, data: bytes) -> bool:
    tag = (o["etag"] or "").strip('"')
    return (o["size"] is None or len(data) == int(o["size"])) and (
        not re.fullmatch(r"[0-9a-f]{32}", tag) or hashlib.md5(data).hexdigest() == tag)  # noqa: S324


def settle(*paths: pathlib.Path) -> None:
    """Wait until these are on the card. Only these: os.sync() waits for all of berry."""
    for p in paths:
        fd = os.open(p, os.O_RDONLY)
        try:
            os.fsync(fd)
        finally:
            os.close(fd)


def not_found(e: urllib.error.HTTPError) -> bool:
    """Storage says 400 for a refused key too; only its own "no such object" means deleted."""
    if e.code not in (400, 404):
        return False
    try:
        return str(json.loads(e.read()).get("statusCode")) == "404"
    except (OSError, ValueError, AttributeError):
        return False


def fetch_photo(base: str, key: str, o: dict) -> str:
    dst = photo_file(o)
    if dst.exists() and sound(o, dst.read_bytes()):  # a file the SD card damaged is fetched again
        return "kept"
    url = f"{base}/storage/v1/object/authenticated/{o['bucket']}/{urllib.parse.quote(o['name'])}"
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {key}", "apikey": key,
                                               "User-Agent": "backup/1"})
    for wait in (2, 5, 0):
        try:
            with urllib.request.urlopen(req, timeout=60) as r:  # noqa: S310
                data = r.read()
        except urllib.error.HTTPError as e:
            if not_found(e):
                return "gone"
        except (OSError, http.client.HTTPException):
            pass
        else:
            if sound(o, data):
                part = dst.with_suffix(".part")
                with part.open("wb") as f:
                    f.write(data)
                    f.flush()
                    os.fsync(f.fileno())
                part.rename(dst)
                return "new"
        time.sleep(wait)
    return "failed"


def stamp_now() -> str:
    return datetime.datetime.now(datetime.UTC).strftime("%Y%m%dT%H%M%SZ")


def project_url() -> str:
    for line in URL_ENV_FILE.read_text().splitlines():
        if line.startswith("SNOUTBOOK_SUPABASE_URL="):
            return line.split("=", 1)[1].strip().strip("'\"").rstrip("/")
    raise SystemExit("SNOUTBOOK_SUPABASE_URL is not set")


def dump() -> int:
    t0 = time.monotonic()
    (DEST / "db").mkdir(exist_ok=True)
    (DEST / "photos").mkdir(exist_ok=True)
    stamp = stamp_now()
    work = DEST / "db" / f"{stamp}.partial"
    work.mkdir()
    dump_db(work)
    t_db = time.monotonic() - t0
    live = {t: int(n) for t, n in (x.split("\t") for x in (work / "counts.tsv").read_text().splitlines())}
    held = rows_in_dump(work)
    wrong = [t for t, n in live.items() if t not in NO_DATA and held.get(t) != n]
    if not live or wrong or held.keys() - live.keys():
        say("NOT GOOD: row counts differ in", wrong or "the table list")
        return 1
    say(f"database: {len(live)} tables, {sum(held.values())} rows, counts match,",
        f"{(work / 'db.dump').stat().st_size / 1e6:.1f} MB, {t_db:.0f} s")

    t1 = time.monotonic()
    objs = [json.loads(x) for x in (work / "photos.jsonl").read_text().splitlines()]
    base, key = project_url(), (SECRETS / "service-key").read_text().strip()
    with concurrent.futures.ThreadPoolExecutor(3) as ex:
        res = list(ex.map(lambda o: fetch_photo(base, key, o), objs))
    n = {k: res.count(k) for k in ("new", "kept", "gone", "failed")}
    size = sum(photo_file(o).stat().st_size for o in objs if photo_file(o).exists())
    t_ph = time.monotonic() - t1
    say(f"photos: {len(objs)} in the project, {n}, {size / 1e6:.1f} MB, {t_ph:.0f} s")
    if n["failed"] or n["gone"] > GONE_OK:
        say("NOT GOOD: photo files are missing")
        return 1

    settle(*work.iterdir(), DEST / "photos")  # on the card before the copy is called good
    (work / "meta.json").write_text(json.dumps({
        "good": True, "taken": stamp, "tables": len(live), "rows": sum(held.values()), "photos": n,
        "photo_bytes": size, "seconds_db": round(t_db), "seconds_photos": round(t_ph)}))
    settle(work / "meta.json", work)
    work.rename(DEST / "db" / stamp)
    say("good copy", stamp)
    return 0


def taken(copy: pathlib.Path) -> float:
    return datetime.datetime.strptime(copy.name.removesuffix(".json") + "+0000", "%Y%m%dT%H%M%SZ%z").timestamp()


def good_copies() -> list[pathlib.Path]:
    """Oldest first. A copy without meta.json was never finished or failed its checks."""
    return sorted(m.parent for m in (DEST / "db").glob("*Z/meta.json"))


def prune() -> None:
    """Old copies go, but never the newest good one; then every photo file no copy lists."""
    now = time.time()
    copies = good_copies()
    if not copies:
        return
    for c in copies[:-1]:
        if now - taken(c) > KEEP_DAYS * 86400:
            shutil.rmtree(c)
    for p in (DEST / "db").glob("*.partial"):
        shutil.rmtree(p)
    lists = sorted((DEST / "ids").glob("*Z.json"))
    for i, nxt in zip(lists, lists[1:], strict=False):  # a list speaks until the next one starts
        if now - taken(nxt) > KEEP_DAYS * 86400:
            i.unlink()
    listed = {photo_file(json.loads(x)).name for c in good_copies()
              for x in (c / "photos.jsonl").read_text().splitlines()}
    old = [f for f in (DEST / "photos").iterdir() if f.name not in listed]
    for f in old:
        f.unlink()
    say(f"kept: {len(good_copies())} copies, {len(listed)} photo files; removed {len(old)} photo files")


IDS_SQL = r"""
\set ON_ERROR_STOP on
\pset format unaligned
\pset tuples_only on
\o /out/next.part
select json_build_object(
  'accounts', (select coalesce(json_agg(id order by id), '[]') from auth.users),
  'dogs', (select coalesce(json_agg(id order by id), '[]') from public.dogs),
  'photos', (select coalesce(json_agg(id order by id), '[]') from public.dog_photos));
"""


def on_drive() -> dict[str, str]:
    """Name -> MD5 of our files on Drive. Anything else in the folder is not ours and stays."""
    r = subprocess.run([*RCLONE, "lsjson", "--files-only", "--hash", DRIVE], capture_output=True, timeout=300)
    if r.returncode == 3:  # no such folder: the first upload makes it
        return {}
    if r.returncode:
        raise OSError("Drive did not answer")
    return {f["Name"]: f.get("Hashes", {}).get("md5", "") for f in json.loads(r.stdout)
            if DATE.fullmatch(f["Name"]) or f["Name"] == PART}


def drop_from_drive(name: str) -> None:
    if not (DATE.fullmatch(name) or name == PART) or not re.fullmatch(r"[^:]*:?.+/snoutbook", DRIVE):
        raise SystemExit("refusing to delete outside our folder on Drive")
    # Past the trash: a deleted account must really be gone.
    subprocess.run([*RCLONE, "deletefile", "--drive-use-trash=false", f"{DRIVE}/{name}"],
                   check=True, capture_output=True, timeout=300)


def drop_old_from_drive() -> int:
    """Also when no new copy gets there, but never the newest one."""
    today = datetime.datetime.now(datetime.UTC).date()
    old = [d for d in sorted(n for n in on_drive() if n != PART)[:-1]
           if (today - datetime.date.fromisoformat(d)).days >= KEEP_DAYS]  # whole days: gone by day 14
    for d in old:
        drop_from_drive(d)
    return len(old)


def send(copy: pathlib.Path) -> str:
    """tar | age | rclone, without a file in between. The MD5 of what was sent."""
    objs = [json.loads(x) for x in (copy / "photos.jsonl").read_text().splitlines()]
    age = subprocess.Popen(["age", "-R", str(RECIPIENT)], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    up = subprocess.Popen([*RCLONE, "rcat", f"{DRIVE}/{PART}"], stdin=subprocess.PIPE,
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    whole = []

    def pack() -> None:
        try:
            with tarfile.open(fileobj=age.stdin, mode="w|") as tar:
                tar.add(copy, f"db/{copy.name}")
                for i in sorted((DEST / "ids").glob("*Z.json")):  # not the one `watch` is writing
                    tar.add(i, f"ids/{i.name}")
                for f in sorted({photo_file(o) for o in objs}):
                    if f.exists():  # one deleted between the snapshot and the download never came
                        tar.add(f, f"photos/{f.name}")
            age.stdin.close()  # type: ignore[union-attr]
            whole.append(True)
        except (OSError, tarfile.TarError):
            age.kill()  # or a shortened copy would look like a finished one

    t = threading.Thread(target=pack)
    t.start()
    md5 = hashlib.md5()  # noqa: S324
    try:
        while data := age.stdout.read(1 << 20):  # type: ignore[union-attr]
            md5.update(data)
            up.stdin.write(data)  # type: ignore[union-attr]
        t.join()
        if age.wait() or not whole:
            raise OSError("not packed")
        up.stdin.close()  # type: ignore[union-attr]
        if up.wait(timeout=1800):
            raise OSError("not uploaded")
    finally:
        # Stopped or failed. rclone runs under sudo and may still finish the half file, but
        # that one is called PART, never a date, and the next run deletes it.
        for p in (up, age):
            if p.poll() is None:
                p.kill()
                p.wait()
        t.join()
    return md5.hexdigest()


def sent_last() -> dict:
    try:
        return dict(json.loads((DEST / "offsite.json").read_text()))
    except (OSError, ValueError, TypeError):  # none yet, or the card lost it: then it is sent again
        return {}


def offsite() -> int:
    if not RECIPIENT.exists():
        say("no key to lock with: nothing goes to Drive")
        return 0
    copies = good_copies()
    if not copies:
        say("no good copy to send")
        return 1
    copy = copies[-1]
    date = f"{copy.name[:4]}-{copy.name[4:6]}-{copy.name[6:8]}"
    note, last = DEST / "offsite.json", sent_last()
    try:
        old = drop_old_from_drive()
        there = on_drive()
        if last.get("copy") != copy.name or there.get(date, "none") != last.get("md5"):
            if PART in there:  # a stopped upload
                drop_from_drive(PART)
            md5 = send(copy)
            if on_drive().get(PART) != md5:
                drop_from_drive(PART)
                raise OSError("the checksum there differs")
            if date in there:  # an earlier copy of this day. Overwriting would keep it as an old version
                drop_from_drive(date)
            subprocess.run([*RCLONE, "moveto", f"{DRIVE}/{PART}", f"{DRIVE}/{date}"],
                           check=True, capture_output=True, timeout=300)
            if on_drive().get(date) != md5:
                raise OSError("it did not get its name")
            tmp = note.with_suffix(".tmp")
            tmp.write_text(json.dumps({"date": date, "copy": copy.name, "md5": md5}))
            settle(tmp)
            tmp.rename(note)
    except (OSError, ValueError, subprocess.SubprocessError) as e:
        say(f"not on Drive: {e if type(e) is OSError else type(e).__name__}")
        return 1
    say(f"on Drive: {date}, checksum right; {old} old ones deleted")
    return 0


def list_ids() -> None:
    box = DEST / "ids"
    box.mkdir(exist_ok=True)
    live_sql(box, IDS_SQL, "snoutbook-backup-ids", 120)
    part, lists = box / "next.part", sorted(box.glob("*Z.json"))
    json.loads(part.read_text())
    if lists and lists[-1].read_bytes() == part.read_bytes():
        part.unlink()
        os.utime(lists[-1])  # its time says how lately it was still true
    else:
        part.rename(box / f"{stamp_now()}.json")


def watch() -> int:
    try:
        list_ids()
    except (OSError, ValueError, subprocess.SubprocessError) as e:
        say(f"live ids not read: {type(e).__name__}")  # told below once the list is old
    copies, lists = good_copies(), sorted((DEST / "ids").glob("*Z.json"))
    ages = [("good copy", taken(copies[-1]) if copies else 0),
            ("list of live ids", lists[-1].stat().st_mtime if lists else 0)]
    if RECIPIENT.exists():
        copy = sent_last().get("copy")
        ages.append(("copy on Drive", taken(pathlib.Path(copy)) if copy else 0))
    old = []
    for what, at in ages:
        if time.time() - at > ALERT_HOURS * 3600:
            old.append(f"newest {what}: " + (time.strftime("%d %b %H:%M", time.localtime(at)) if at else "none"))
    args = (["raise", "snoutbook-backup", "--source", "snoutbook-backup", "--msg", "; ".join(old)] if old
            else ["clear", "snoutbook-backup"])
    subprocess.run([*BERRY_ALERT, *args], check=True, timeout=30, stdout=subprocess.DEVNULL)
    return 0


@contextlib.contextmanager
def alone() -> Iterator[None]:
    """One at a time: two would delete each other's work."""
    with (DEST / "lock").open("w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            say("another backup is running")
            sys.exit(1)
        yield


def nightly() -> int:
    try:
        return dump()
    finally:  # old copies go even when no new one comes, but not when the job is being stopped
        e = sys.exception()
        if not (isinstance(e, SystemExit) and e.code == 143):
            prune()


def job() -> int:
    """What the idle gate starts, again and again until it returns 0. So a copy that is
    already good isn't made again because Drive was away, and Drive isn't left with old
    copies because the project was."""
    copies = good_copies()
    fresh = bool(copies) and time.time() - taken(copies[-1]) < FRESH_HOURS * 3600
    try:
        r = (prune() or 0) if fresh else nightly()
    except (Exception, SystemExit) as e:  # noqa: BLE001 (SIGTERM is a SystemExit too, and goes on below)
        if isinstance(e, SystemExit) and e.code == 143:
            raise
        say(f"no new copy: {type(e).__name__}")
        r = 1
    return offsite() or r


if __name__ == "__main__":
    os.umask(0o077)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))  # so that the container goes too
    todo = {"job": job, "nightly": nightly, "once": dump, "offsite": offsite}.get(" ".join(sys.argv[1:]))
    if sys.argv[1:] == ["watch"]:
        sys.exit(watch())
    if not todo:
        sys.exit(__doc__)
    with alone():
        sys.exit(todo())
