#!/usr/bin/env python3
"""Restore a copy made by supabase_backup.py into a throwaway Postgres and prove it.

  rehearse_restore.py [--new-project] [<stamp>]     newest good copy when no stamp is given

Without --new-project the whole copy is restored as it is. With it, the way back into
a NEW Supabase project is rehearsed: the auth and storage schemas are already there,
our migrations build the rest, and only the rows are loaded, as the `postgres` role,
which is no superuser there either (load_rows.sh, the same file restore_project.py
uses). It also acts as if an account, a dog and a photo had been deleted after the copy.

Nothing here can reach the live project: the two containers sit on a docker
network without a way out, and no secret of the project is read. The restored
database lives in WORK and is deleted at the end, whatever happens. Prints
counts and times only, never a row.
"""

from __future__ import annotations

import base64
import collections
import hashlib
import hmac
import http.server
import json
import os
import pathlib
import re
import secrets
import shutil
import subprocess
import sys
import threading
import time
import urllib.parse
import urllib.request

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))  # -I leaves it out
import restore_project  # noqa: E402
import supabase_backup as backup  # noqa: E402

DEST = pathlib.Path(os.environ.get("BACKUP_DEST", "/srv/backups/snoutbook/supabase"))
WORK = pathlib.Path(os.environ.get("RESTORE_WORK", "/srv/backups/tmp-test/snoutbook/restore"))
HERE = pathlib.Path(__file__).resolve().parent
MIGRATIONS = HERE.parents[2] / "supabase/migrations"  # only in a checkout, not where the job is installed
DB_IMAGE = "supabase/postgres:17.6.1.178"
AUTH_IMAGE = "supabase/gotrue:v2.200.0"
AI_IMAGE = "snoutbook-ai:current"  # only for its Pillow, to open photos
NET = DB = "snoutbook-restore"
AUTH = "snoutbook-restore-auth"
bad: list[str] = []


def say(*a: object) -> None:
    print(time.strftime("%H:%M:%S"), *a, flush=True)


def check(ok: bool, what: str) -> None:
    say("ok  " if ok else "FAIL", what)
    if not ok:
        bad.append(what)


def run(*cmd: str, **kw: object) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, check=False, capture_output=True, text=True, **kw)  # type: ignore[call-overload]


def sql(q: str) -> str:
    r = run("docker", "exec", "-i", DB, "psql", "-XqAt", "-v", "ON_ERROR_STOP=1", "-U", "supabase_admin",
            "-h", "localhost", "-d", "postgres", input=q)
    if r.returncode:
        raise SystemExit("query failed: " + r.stderr.splitlines()[0][:200])
    return r.stdout.strip()


def cleanup() -> None:
    run("docker", "rm", "-f", "-v", AUTH, DB)
    run("docker", "network", "rm", NET)
    # The files belong to the container's postgres user, so a container removes them.
    if (WORK / "pg").exists():
        run("docker", "run", "--rm", "--network=none", "-v", f"{WORK}:/w", "--entrypoint", "rm", DB_IMAGE,
            "-rf", "/w/pg")
    shutil.rmtree(WORK / "new", ignore_errors=True)


def jwt(secret: str, role: str) -> str:
    def b(x: bytes) -> str:
        return base64.urlsafe_b64encode(x).rstrip(b"=").decode()
    body = b(b'{"alg":"HS256","typ":"JWT"}') + "." + b(json.dumps(
        {"role": role, "iss": "supabase", "exp": int(time.time()) + 600}).encode())
    return body + "." + b(hmac.new(secret.encode(), body.encode(), hashlib.sha256).digest())


def post(url: str, body: dict, token: str) -> dict:
    req = urllib.request.Request(url, json.dumps(body).encode(),
                                 {"Content-Type": "application/json", "Authorization": f"Bearer {token}"})
    with urllib.request.urlopen(req, timeout=20) as r:  # noqa: S310
        return json.load(r)


def start(copy: pathlib.Path, fresh: bool) -> None:
    pw = secrets.token_hex(16)
    (WORK / "pg").mkdir(parents=True)
    os.environ["POSTGRES_PASSWORD"] = pw  # by name only, so it is on no command line
    run("docker", "network", "create", "--internal", NET)
    r = run("docker", "run", "-d", "--name", DB, "--network", NET, "--memory=1200m", "-e", "POSTGRES_PASSWORD",
            "-v", f"{WORK}/pg:/var/lib/postgresql/data", "-v", f"{copy}:/copy:ro", "-v", f"{HERE}:/tool:ro",
            *(("-v", f"{MIGRATIONS}:/migrations:ro") if fresh else ()), DB_IMAGE)
    if r.returncode:
        raise SystemExit("no database container: " + r.stderr[-300:])
    for _ in range(90):
        # First start runs its own setup on a socket only; localhost answers once that is over.
        if run("docker", "exec", DB, "pg_isready", "-h", "localhost", "-U", "supabase_admin").returncode == 0:
            break
        time.sleep(2)
    else:
        raise SystemExit("the throwaway Postgres never came up")


def restore(copy: pathlib.Path) -> None:
    t = time.monotonic()
    # The image brings empty auth/storage schemas; the copy has the real ones.
    sql("drop schema if exists auth, storage, public, supabase_migrations cascade;")
    r = run("docker", "exec", "-i", DB, "sh", "-c",
            "pg_restore -h localhost -U supabase_admin -d postgres", stdin=(copy / "db.dump").open("rb"))
    errs = [x for x in r.stderr.splitlines() if "error:" in x]
    say(f"restore took {time.monotonic() - t:.0f} s, {len(errs)} errors")
    for e in errs[:12]:
        # The first line of an error names an object; DETAIL lines (row values) are never shown.
        say("   ", re.sub(r"\s+", " ", e)[:200])
    check(not errs, "pg_restore without errors")


def sh(what: str, script: str) -> bool:
    t = time.monotonic()
    r = run("docker", "exec", "-i", "-e", "PGHOST=localhost", "-e", "PGDATABASE=postgres", "-e", "PGPASSWORD", DB,
            "sh", "-c", script)
    errs = [x for x in r.stderr.splitlines() if re.search("error:|ERROR:", x)]
    for e in errs[:8]:
        say("   ", e[:200])
    check(r.returncode == 0 and not errs, f"{what} ({time.monotonic() - t:.0f} s)")
    return r.returncode == 0 and not errs


def new_project(copy: pathlib.Path) -> bool:
    """What a new project has (auth, storage), then our migrations, then the rows."""
    sql("drop schema if exists auth, storage, supabase_migrations cascade;")
    os.environ["PGPASSWORD"] = os.environ["POSTGRES_PASSWORD"]
    return (
        sh("stand-in for a new project's auth and storage",
           "pg_restore -l --schema-only /copy/db.dump | grep -E ' (auth|storage) '"
           " | grep -vE ' public | POLICY | TRIGGER auth ' > /tmp/managed.list"
           " && pg_restore -U supabase_admin -d postgres -L /tmp/managed.list /copy/db.dump"
           # the sign-in server's own record of its setup, which a new project has too
           " && pg_restore -U supabase_admin -d postgres --data-only -n auth -t schema_migrations /copy/db.dump")
        and sql("select rolsuper from pg_roles where rolname = 'postgres';") == "f"
        and sh("all migrations, as postgres",
               # up to the copy's last one, and the list of them that `supabase db push` keeps
           "last=$(pg_restore --data-only -n supabase_migrations -t schema_migrations -f - /copy/db.dump"
           " | grep -oE '^[0-9]{14}' | sort | tail -n 1); cd /migrations;"
           " files=$(ls | awk -v l=$last 'substr($0, 1, 14) <= l');"
           " psql -XqU postgres -v ON_ERROR_STOP=1 $(printf -- '-f %s ' $files) >/dev/null &&"
           " { echo 'create schema supabase_migrations; create table supabase_migrations.schema_migrations (version text);';"
           " for f in $files; do"
           " echo \"insert into supabase_migrations.schema_migrations values (left('$f', 14));\"; done; }"
           " | psql -XqU postgres -v ON_ERROR_STOP=1")
        and load(copy))


def load(copy: pathlib.Path) -> bool:
    """As restore_project.py does it: from its own container, as postgres."""
    t = time.monotonic()
    new = WORK / "new"
    new.mkdir()
    (new / "db-url").write_text(f"postgresql://postgres:{os.environ['POSTGRES_PASSWORD']}@{DB}:5432/postgres?sslmode=disable")
    (new / "service-key").write_text("made-up")
    backup.NETWORK = NET
    restore_project.refuse_live = lambda *_a: None  # it reads the live address; tested on its own
    backup.write_service(new, (new / "db-url").read_text())
    try:
        restore_project.psql(new, copy, "sh /tool/load_rows.sh /out/db.dump")
    except SystemExit as e:
        check(False, f"rows loaded, as postgres: {e}")
        return False
    check(True, f"rows loaded, as postgres ({time.monotonic() - t:.0f} s)")
    return True


def prove(copy: pathlib.Path, fresh: bool) -> None:
    want = dict(x.split("\t") for x in (copy / "counts.tsv").read_text().splitlines())
    left_out = {"auth.sessions", "auth.refresh_tokens", "auth.mfa_amr_claims", "auth.one_time_tokens",
                "auth.flow_state"}
    ns = "('public','auth','storage','supabase_migrations')"
    if fresh:  # the platform keeps these itself, and uploads make storage's rows again
        want = {t: n for t, n in want.items() if t.startswith(("public.", "auth.")) and t != "auth.schema_migrations"}
        ns = "('public')"
    q = " union all ".join(
        "select '{0}', count(*) from {1}".format(t, ".".join(f'"{p}"' for p in t.split("."))) for t in want)
    got = dict(x.split("|") for x in sql(q + ";").splitlines())
    diff = [t for t in want if t not in left_out and got.get(t) != want[t]]
    check(not diff, f"rows per table as live had them: {len(want.keys() - left_out)} tables, "
                    f"{sum(int(got[t]) for t in got)} rows" + (f"; differ: {diff}" if diff else ""))

    toc = run("docker", "exec", DB, "pg_restore", "-l", "/copy/db.dump").stdout
    kinds = collections.Counter(m[1] for m in re.finditer(
        r"^\d+; \d+ \d+ (POLICY|FUNCTION|TRIGGER|ROW SECURITY|FK CONSTRAINT) " + ("public " if fresh else ""), toc, re.M))
    have = dict(x.split("|") for x in sql(f"""
      select 'POLICY', count(*) from pg_policies where schemaname in {ns}
      union all select 'FUNCTION', count(*) from pg_proc where pronamespace::regnamespace::text in {ns} and prokind = 'f'
      union all select 'TRIGGER', count(*) from pg_trigger t join pg_class c on c.oid = tgrelid
        where not tgisinternal and relnamespace::regnamespace::text in {ns}
      union all select 'ROW SECURITY', count(*) from pg_class where relrowsecurity
        and relnamespace::regnamespace::text in {ns}
      union all select 'FK CONSTRAINT', count(*) from pg_constraint where contype = 'f'
        and connamespace::regnamespace::text in {ns};""").splitlines())
    for k in ("ROW SECURITY", "POLICY", "FUNCTION", "TRIGGER", "FK CONSTRAINT"):
        check(int(have[k]) == kinds[k] > 0, f"{k.lower()}: {have[k]} of {kinds[k]}")
    open_tables = sql("select count(*) from pg_class where relnamespace = 'public'::regnamespace "
                      "and relkind = 'r' and not relrowsecurity;")
    check(open_tables == "0", f"public tables without row security: {open_tables}")

    objs = [json.loads(x) for x in (copy / "photos.jsonl").read_text().splitlines()]
    files = [DEST / "photos" / f"{o['id']}.{o['version'] or 'none'}" for o in objs]
    there = [f for f in files if f.exists()]
    check(len(there) >= len(files) - 5, f"photo files on disk: {len(there)} of {len(files)}")
    some = secrets.SystemRandom().sample(there, min(12, len(there)))
    r = run("docker", "run", "--rm", "-i", "--network=none", "--user", f"{os.getuid()}:{os.getgid()}",
            "-v", f"{DEST}/photos:/p:ro", "--entrypoint", "python", AI_IMAGE, "-c",
            "import sys\nfrom PIL import Image\nn=0\n"
            "for x in sys.stdin.read().split():\n i=Image.open('/p/'+x); i.load(); n+=min(i.size)>50\nprint(n)",
            input="\n".join(f.name for f in some))
    check(r.stdout.strip() == str(len(some)) and bool(some), f"photos opened: {r.stdout.strip()} of {len(some)}")


class Storage(http.server.BaseHTTPRequestHandler):
    """In place of Supabase Storage: remembers name and checksum of each upload."""

    got: dict[str, str] = {}

    def do_POST(self) -> None:  # noqa: N802
        body = self.rfile.read(int(self.headers["Content-Length"]))
        self.got[urllib.parse.unquote(self.path.removeprefix("/storage/v1/object/"))] = hashlib.md5(body).hexdigest()  # noqa: S324
        self.send_response(200)
        self.end_headers()

    def log_message(self, *_a: object) -> None: ...


def prove_the_rest(copy: pathlib.Path) -> None:
    """Steps 2 and 3 of restore_project.py. One account, one dog and one photo are missing
    from a made-up list: they go, everything else stays, and the other photos are uploaded."""
    n = "select (select count(*) from auth.users) || ' ' || (select count(*) from public.dogs) || ' ' || " \
        "(select count(*) from public.push_queue);"
    accounts, dogs, _ = map(int, sql(n).split())
    ids = json.loads(sql("""select json_build_object('accounts', (select json_agg(id) from auth.users),
      'dogs', (select json_agg(id) from public.dogs), 'photos', (select json_agg(id) from public.dog_photos));"""))
    # the newest account: the sign-in check below takes the oldest one
    last = sql("select id from auth.users order by created_at desc limit 1;")
    ids["accounts"].remove(last)
    # The hard case for a photo: it is the one its dog is shown with.
    photo, shown = sql("""select d.primary_photo_id, d.id from public.dogs d where d.status = 'active' and
      (select count(*) from public.dog_photos p where p.dog_id = d.id) > 1 limit 1;""").split("|")
    ids["photos"].remove(photo)
    dog = sql(f"""select id from public.dogs d where id <> '{shown}' and status = 'active' and not exists
      (select 1 from public.reports r where r.dog_id = d.id and r.handled_at is null) limit 1;""")
    ids["dogs"].remove(dog)
    # Deleted by its owner too, but the copy still has an open report on it.
    reported = next(x for x in ids["dogs"] if x != shown)
    ids["dogs"].remove(reported)
    sql("insert into public.reports (target_type, dog_id, body_snapshot, reason, reporter_id)"
        f" values ('dog', '{reported}', 'x', 'other', null);")
    objs = [json.loads(x) for x in (copy / "photos.jsonl").read_text().splitlines()]
    for o in objs:  # whose photo it was; copies from before 26 December 2026 don't say
        o.setdefault("owner", "00000000-0000-4000-8000-000000000001")
    # Someone who came after the list was written: missing from it, and not to be deleted.
    young = sql("""update auth.users set created_at = now() where id = (select id from auth.users
      where id <> (select id from auth.users order by created_at desc limit 1)
      and encrypted_password is distinct from '' order by created_at desc limit 1) returning id;""")
    ids["accounts"].remove(young)
    # An account that had deleted a dog, and a pin with the small picture of the deleted photo.
    sql(f"update public.dogs set deleted_by = '{last}' where id = '{shown}';"
        f" update public.map_pins set thumb = 'x' where dog_id = '{shown}';")
    # A folder like DEST, so that the real copy is never written to.
    mine = WORK / "new/db" / copy.name
    mine.mkdir(parents=True)
    (mine / "meta.json").write_text("{}")
    (mine / "photos.jsonl").write_text("".join(json.dumps(o) + "\n" for o in objs))
    (WORK / "new/photos").symlink_to(DEST / "photos")
    (WORK / "new/list.json").write_text(json.dumps(ids))
    then = time.time() - 60
    os.utime(WORK / "new/list.json", (then, then))
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Storage)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    (WORK / "new/url").write_text(f"http://127.0.0.1:{server.server_port}")
    sql("insert into storage.buckets (id, name) select x, x from jsonb_array_elements_text('" + json.dumps(
        sorted({o["bucket"] for o in objs})) + "'::jsonb) x on conflict do nothing; insert into storage.objects"
        " (bucket_id, name) select x ->> 'bucket', x ->> 'name' from jsonb_array_elements('"
        + json.dumps(objs).replace("'", "''") + "'::jsonb) x;")
    backup.DEST = WORK / "new"
    done = restore_project.main(["--go-on", str(WORK / "new"), str(mine), str(WORK / "new/list.json")])
    gone = {last, dog, photo}
    want = {f"{o['bucket']}/{o['name']}": hashlib.md5(backup.photo_file(o).read_bytes()).hexdigest()  # noqa: S324
            for o in objs if not gone & {x.split(".")[0] for x in o["name"].split("/")}}
    check(done == 0 and Storage.got == want and 0 < len(want) < len(objs),
          f"photos uploaded: {len(Storage.got)} of {len(objs)}, without those of what was deleted")
    owned = sql("select count(*) from storage.objects where owner_id is not null;")
    check(int(owned) == sum(bool(o["owner"]) and f"{o['bucket']}/{o['name']}" in want for o in objs),
          f"photos that have their owner again: {owned}")
    a, g, q = map(int, sql(n).split())
    left = sql(f"select count(*) from public.dog_photos where dog_id = '{dog}';")
    still = int(sql(f"""select (select count(*) from auth.users where id = '{last}')
      + (select count(*) from public.dogs where id = '{dog}')
      + (select count(*) from public.dog_photos where id = '{photo}');"""))
    check((a, g, q, left, still) == (accounts - 1, dogs - 1, 0, "0", 0),
          "one account, one dog and one photo deleted again, nothing else; no push waits")
    check(sql(f"""select count(*) from public.dogs d join public.dog_photos p on p.id = d.primary_photo_id
      where d.id = '{shown}' and p.dog_id = d.id and p.id <> '{photo}' and p.type <> 'nose' and d.photo_base64 is null
      and d.key_photo_crop is null and d.deleted_by is null
      and not exists (select 1 from public.map_pins m where m.dog_id = d.id and m.thumb is not null);""") == "1",
          "the dog of the deleted main photo is shown with another one")
    check(sql(f"select status from public.dogs where id = '{reported}';") == "deleted",
          "a dog with an open report stays, hidden")
    check(sql(f"select count(*) from auth.users where id = '{young}';") == "1", "someone who came after the list stays")
    for kind in ("accounts", "dogs", "photos"):
        (WORK / "new/list.json").write_text(json.dumps({**ids, kind: ids[kind][:1]}))
        try:
            restore_project.main(["--go-on", str(WORK / "new"), str(mine), str(WORK / "new/list.json")])
            said = "nothing"
        except SystemExit as e:
            said = str(e)
        check("after the trouble" in said and int(sql(n).split()[0]) == a, f"a list that lost its {kind} is refused")


def prove_sign_in() -> None:
    key, pw = secrets.token_hex(32), os.environ["POSTGRES_PASSWORD"]
    sql(f"alter role supabase_auth_admin login password '{pw}';")
    os.environ["DATABASE_URL"] = f"postgres://supabase_auth_admin:{pw}@{DB}:5432/postgres"
    os.environ["GOTRUE_JWT_SECRET"] = key
    env = {"GOTRUE_API_HOST": "0.0.0.0", "GOTRUE_API_PORT": "9999", "API_EXTERNAL_URL": "http://localhost",  # noqa: S104
           "GOTRUE_SITE_URL": "http://localhost", "GOTRUE_DB_DRIVER": "postgres", "GOTRUE_JWT_EXP": "600",
           "GOTRUE_JWT_AUD": "authenticated", "GOTRUE_JWT_ADMIN_ROLES": "service_role",
           "GOTRUE_JWT_DEFAULT_GROUP_NAME": "authenticated", "GOTRUE_EXTERNAL_EMAIL_ENABLED": "true"}
    r = run("docker", "run", "-d", "--name", AUTH, "--network", NET, "--memory=256m", "-e", "DATABASE_URL",
            "-e", "GOTRUE_JWT_SECRET", *(x for k, v in env.items() for x in ("-e", f"{k}={v}")), AUTH_IMAGE)
    if r.returncode:
        raise SystemExit("no sign-in container")
    ip = run("docker", "inspect", AUTH, "-f", "{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}").stdout.strip()
    up = False
    for _ in range(40):
        try:
            urllib.request.urlopen(f"http://{ip}:9999/health", timeout=3)  # noqa: S310
            up = True
            break
        except OSError:
            if run("docker", "inspect", AUTH, "-f", "{{.State.Running}}").stdout.strip() != "true":
                break
            time.sleep(1)
    check(up, "sign-in server starts on the restored accounts")
    if not up:
        return
    n, with_pw, no_identity = sql("""select count(*), count(*) filter (where encrypted_password like '$2%'),
      count(*) filter (where not exists (select 1 from auth.identities i where i.user_id = u.id))
      from auth.users u;""").split("|")
    say(f"accounts: {n}, with a password hash: {with_pw}, without an identity: {no_identity}")
    uid, mail = sql("""select u.id, u.email from auth.users u join public.profiles p on p.id = u.id
      where u.email_confirmed_at is not null and u.encrypted_password like '$2%'
      order by u.created_at limit 1;""").split("|")
    link = post(f"http://{ip}:9999/admin/generate_link", {"type": "magiclink", "email": mail}, jwt(key, "service_role"))
    s = post(f"http://{ip}:9999/verify", {"type": "magiclink", "token_hash": link["hashed_token"]}, jwt(key, "anon"))
    same = s.get("user", {}).get("id") == uid
    check(same and bool(s.get("access_token")), "a restored account signs in and gets its own id")
    claims = json.dumps({"sub": uid, "role": "authenticated"})
    own = sql(f"begin; set local role authenticated; select set_config('request.jwt.claims', '{claims}', true) is null;"
              f" select count(*) from public.profiles where id = '{uid}'; rollback;").splitlines()[-1]
    check(own == "1", "signed in, the account reads its own profile through row security")


def main() -> int:
    args = sys.argv[1:]
    fresh = "--new-project" in args
    args = [a for a in args if a != "--new-project"]
    good = sorted(p.parent for p in (DEST / "db").glob("*Z/meta.json"))
    copy = DEST / "db" / args[0] if args else (good[-1] if good else None)
    if copy not in good:
        raise SystemExit("no good copy")
    if fresh and not MIGRATIONS.is_dir():
        raise SystemExit("--new-project needs our migrations: run it from a checkout of the repo")
    t0 = time.monotonic()
    cleanup()
    try:
        say("restoring", copy.name)
        start(copy, fresh)
        if fresh and not new_project(copy):
            return 1
        if not fresh:
            restore(copy)
        prove(copy, fresh)
        if fresh:
            prove_the_rest(copy)
        prove_sign_in()
    finally:
        cleanup()
        check(not (WORK / "pg").exists() and not (WORK / "new").exists(), "restored copy deleted")
    say(f"{'NOT PROVEN' if bad else 'PROVEN'} in {time.monotonic() - t0:.0f} s")
    return 1 if bad else 0


if __name__ == "__main__":
    os.umask(0o077)
    sys.exit(main())
