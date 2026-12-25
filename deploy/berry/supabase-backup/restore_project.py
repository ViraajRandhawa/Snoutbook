#!/usr/bin/env python3
"""Fill a NEW Supabase project from a copy. RESTORE.md says what comes before and after.

  restore_project.py [--old-project <ref>] [--go-on] <folder of the new project> <copy> <list of ids>

  <folder of the new project>  three files, mode 600: url, db-url, service-key
  <copy>                       a folder in `db`; its photo files are in `photos` next to `db`
  <list of ids>                the last DEST/ids file from BEFORE the trouble

1. The rows (load_rows.sh): refused if the project has accounts, or other migrations.
2. What people deleted after the copy is deleted again, and waiting pushes are dropped.
3. The photo files, except those of anything deleted in step 2.

It never writes to the project berry uses (SECRETS). Where berry's files are gone, name that
project with --old-project instead. Step 1 is all or nothing. Stopped in step 2 or 3: run it
again with --go-on, which skips step 1.
Prints counts, never a row.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import http.client
import json
import os
import pathlib
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))  # -I leaves it out
import supabase_backup as b  # noqa: E402

HERE = pathlib.Path(__file__).resolve().parent


SLACK = 300  # a row made while the list was being written


def ref(address: str) -> str:
    """The project's own name, from any of its addresses: API, direct database, pooler."""
    u = urllib.parse.urlsplit(address.strip())
    m = (re.fullmatch(r"postgres\.([a-z0-9]{8,})", urllib.parse.unquote(u.username or ""))
         or re.fullmatch(r"(?:db\.)?([a-z0-9]{8,})\.supabase\.co", u.hostname or ""))
    if not m:
        raise SystemExit("this address doesn't say which project it is: use the ones from Supabase's dashboard")
    return m[1]


def refuse_live(new: pathlib.Path, old: str = "") -> None:
    here = b.SECRETS / "db-url"
    if here.exists():
        old = ref(here.read_text())
    if not old:
        raise SystemExit("berry's own db-url isn't here: name the old project with --old-project")
    db, url = (ref((new / f).read_text()) for f in ("db-url", "url"))
    if old in (db, url):
        raise SystemExit("that is the project berry uses now: refused")
    if db != url:
        raise SystemExit("db-url and url are of two different projects: refused")


def bye_sql(ids: dict[str, list[str]], until: float) -> str:
    """What ``ids`` lacks although it was there while the list was true: its owner deleted it.
    Newer rows are nobody's deletion, the list just doesn't know them yet."""
    if not ids.get("accounts") or not ids.get("dogs"):
        raise SystemExit("this list is empty: it is from after the trouble, take an earlier one")
    quoted = json.dumps(ids).replace("'", "''")
    at = f"to_timestamp({int(until) - SLACK})"
    return f"""
with keep as (select '{quoted}'::jsonb as j), had (kind, id) as (
  select 'accounts', id::text from auth.users where created_at < {at}
  union all select 'dogs', id from public.dogs where created_at < {at}
  union all select 'photos', id from public.dog_photos where created_at < {at}),
bye as (select kind, id from had, keep where not (j -> kind) ? id)
select json_build_object('had', (select json_object_agg(kind, n) from (select kind, count(*) n from had group by 1) h),
  'accounts', (select coalesce(json_agg(id), '[]') from bye where kind = 'accounts'),
  'dogs', (select coalesce(json_agg(id), '[]') from bye where kind = 'dogs'),
  'photos', (select coalesce(json_agg(id), '[]') from bye where kind = 'photos'));
"""


def plausible(bye: dict) -> None:
    had = bye["had"] or {}
    if not had.get("accounts") or not had.get("dogs"):
        raise SystemExit("this project has no accounts or no dogs: the rows were never loaded, leave out --go-on")
    for kind in ("accounts", "dogs", "photos"):
        # More than a few, and more than a fifth: that is a data loss, not people deleting.
        if len(bye[kind]) > max(3, had.get(kind, 0) / 5):
            raise SystemExit(f"this list lacks {len(bye[kind])} of {had[kind]} {kind}: it is from after the trouble,"
                             " take an earlier one")


def again_sql(bye: dict) -> str:
    """Delete them. Prints the dogs that stay: a report on them is still open in the copy."""
    quoted = json.dumps({k: bye[k] for k in ("accounts", "dogs", "photos")}).replace("'", "''")
    return f"""
begin;
create temp table bye on commit drop as
  select kind, id from jsonb_each('{quoted}'::jsonb) j (kind, v), jsonb_array_elements_text(v) id;
do $$ begin
  perform public.erase_dog(d.id, false) from public.dogs d join bye on bye.kind = 'dogs' and bye.id = d.id;
  -- As when people do it in the app: nobody's id stays on a dog.
  update public.dogs set deleted_by = null where deleted_by::text in (select id from bye where kind = 'accounts');
  -- The owner of a deleted main photo had chosen another one first. We don't know which: the
  -- oldest one left, in its middle, without the small pictures, which still show the deleted one.
  update public.map_pins set thumb = null where dog_id in (
    select d.id from public.dogs d join bye on bye.kind = 'photos' and bye.id = d.primary_photo_id);
  update public.dogs d set photo_base64 = null, key_photo_crop = null, key_photo_focus = null, primary_photo_id = (
      select p.id from public.dog_photos p where p.dog_id = d.id and p.type in ('body', 'face')
        and p.id not in (select id from bye where kind = 'photos')
        and not exists (select 1 from public.photo_holds h where h.photo_id = p.id)
      order by p.created_at, p.id limit 1)
    where d.primary_photo_id in (select id from bye where kind = 'photos');
  delete from public.dog_photos p using bye where bye.kind = 'photos' and p.id = bye.id;
  delete from auth.users u using bye where bye.kind = 'accounts' and u.id::text = bye.id;
  delete from public.push_queue;
end $$;
select coalesce(json_agg(d.id), '[]') from public.dogs d join bye on bye.kind = 'dogs' and bye.id = d.id;
commit;
"""


def psql(conf: pathlib.Path, copy: pathlib.Path, script: str, stdin: str = "") -> str:
    cmd = b.docker(copy, "sh", "-c", script, conf=conf, net=True)
    r = subprocess.run([*cmd[:cmd.index(b.IMAGE)], "-v", f"{HERE}:/tool:ro", *cmd[cmd.index(b.IMAGE):]],
                       input=stdin, capture_output=True, text=True)
    if r.returncode:
        first = next((x for x in r.stderr.splitlines() if "ERROR" in x or "FATAL" in x), "no answer")
        raise SystemExit(first[:200])
    return r.stdout.strip()


def wanted(o: dict, gone: set[str]) -> bool:
    """Object names are <dog>/<photo>.jpg or <account>/<random>.jpg."""
    return not gone & {part.split(".")[0] for part in o["name"].split("/")}


def upload(url: str, key: str, o: dict) -> bool:
    data = b.photo_file(o).read_bytes()
    if not b.sound(o, data):
        return False
    req = urllib.request.Request(
        f"{url}/storage/v1/object/{o['bucket']}/{urllib.parse.quote(o['name'])}", data, method="POST",
        headers={"Authorization": f"Bearer {key}", "apikey": key, "x-upsert": "true",
                 "Content-Type": o.get("type") or "image/jpeg", "cache-control": o.get("cache") or "max-age=3600"})
    for wait in (2, 10, 30, 0):
        try:
            with urllib.request.urlopen(req, timeout=60):  # noqa: S310
                return True
        except urllib.error.HTTPError as e:
            if e.code < 500 and e.code != 429:
                return False
        except (OSError, http.client.HTTPException):
            pass
        time.sleep(wait)
    return False


def owners_sql(objs: list[dict]) -> str:
    """The uploads belong to nobody; the rules let owners delete their own photos."""
    rows = json.dumps([{k: o[k] for k in ("bucket", "name", "owner")} for o in objs if o.get("owner")])
    return ("update storage.objects s set owner_id = o.owner from jsonb_to_recordset('" + rows.replace("'", "''")
            + "'::jsonb) as o(bucket text, name text, owner text) where s.bucket_id = o.bucket and s.name = o.name;")


def main(argv: list[str]) -> int:
    p = argparse.ArgumentParser(usage=__doc__)
    p.add_argument("--old-project", default="")
    p.add_argument("--go-on", action="store_true")
    p.add_argument("paths", nargs=3, type=pathlib.Path)
    a = p.parse_args(argv)
    new, copy, ids = (x.resolve() for x in a.paths)
    refuse_live(new, a.old_project)
    if not (copy / "meta.json").exists():
        raise SystemExit("not a good copy")
    b.DEST = copy.parent.parent  # the photo files that belong to this copy, wherever it was unpacked
    objs = [json.loads(x) for x in (copy / "photos.jsonl").read_text().splitlines()]
    missing = sum(not b.photo_file(o).exists() for o in objs)
    if missing > b.GONE_OK:
        raise SystemExit(f"{missing} of {len(objs)} photo files are not in {b.DEST / 'photos'}")
    wanted_ids, until = json.loads(ids.read_text()), ids.stat().st_mtime
    run = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
    with tempfile.TemporaryDirectory(dir=run) as d:
        conf = pathlib.Path(d)
        b.write_service(conf, (new / "db-url").read_text())
        if not a.go_on:
            psql(conf, copy, "sh /tool/load_rows.sh /out/db.dump")
            b.say("rows loaded")
        run_sql = "psql -XqAt -v ON_ERROR_STOP=1 -f -"
        bye = json.loads(psql(conf, copy, run_sql, bye_sql(wanted_ids, until)))
        plausible(bye)
        # Written down before anything is deleted, or a stop in between would forget it.
        memo = new / f"deleted-again-{copy.name}.json"
        if memo.exists():
            before = json.loads(memo.read_text())
            bye = {**bye, **{k: sorted({*bye[k], *before[k]}) for k in ("accounts", "dogs", "photos")}}
        memo.write_text(json.dumps(bye))
        b.settle(memo, new)
        stay = json.loads(psql(conf, copy, run_sql, again_sql(bye)).splitlines()[-1])
        b.say("deleted again:", {k: len(bye[k]) for k in ("accounts", "dogs", "photos")})
        if stay:
            b.say(f"of these dogs, {len(stay)} stay hidden until the open report on them is handled (RESTORE.md)")
        gone = {i for k in ("accounts", "dogs", "photos") for i in bye[k]} - set(stay)
        objs = [o for o in objs if wanted(o, gone) and b.photo_file(o).exists()]
        url, key = ((new / f).read_text().strip().rstrip("/") for f in ("url", "service-key"))
        with concurrent.futures.ThreadPoolExecutor(3) as ex:
            ok = list(ex.map(lambda o: upload(url, key, o), objs))
        psql(conf, copy, run_sql, owners_sql(objs))
    b.say(f"photos: {sum(ok)} of {len(objs)} uploaded; {missing} were missing in the copy")
    if not all(ok):
        b.say("NOT DONE: run it again with --go-on")
        return 1
    b.say("done")
    return 0


if __name__ == "__main__":
    os.umask(0o077)
    sys.exit(main(sys.argv[1:]))
