#!/usr/bin/env python3
"""Fill a NEW Supabase project from a copy. RESTORE.md says what comes before and after.

  restore_project.py <folder of the new project> <copy> <list of ids>

  <folder of the new project>  three files, mode 600: url, db-url, service-key
  <copy>                       a folder under DEST/db
  <list of ids>                the last DEST/ids file from BEFORE the trouble

1. The rows (load_rows.sh): refused if the project has accounts, or other migrations.
2. What people deleted after the copy is deleted again, and waiting pushes are dropped.
3. The photo files, except those of anything deleted in step 2.

It refuses the project in SECRETS: this never writes to the live one. Step 1 is all or
nothing. Stopped in step 2 or 3: run it again with --go-on, which skips step 1.
Prints counts, never a row.
"""

from __future__ import annotations

import concurrent.futures
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))  # -I leaves it out
import supabase_backup as b  # noqa: E402

HERE = pathlib.Path(__file__).resolve().parent


def ref(db_url: str) -> str:
    """What tells two projects apart: the database user (postgres.<ref>) and host."""
    u = urllib.parse.urlsplit(db_url.strip())
    return f"{u.username}@{u.hostname}"


def refuse_live(new: pathlib.Path) -> None:
    live_db, live_url = (b.SECRETS / "db-url").read_text(), b.project_url()
    if ref((new / "db-url").read_text()) == ref(live_db) or (new / "url").read_text().strip().rstrip("/") == live_url:
        raise SystemExit("that is the project berry uses now: refused")


def again_sql(ids: dict[str, list[str]]) -> str:
    """Delete what ``ids`` lacks. The last line it prints is what was deleted, as JSON."""
    if not ids.get("accounts") or not ids.get("dogs"):
        raise SystemExit("this list is empty: it is from after the trouble, take an earlier one")
    quoted = json.dumps(ids).replace("'", "''")
    return f"""
begin;
create temp table keep on commit drop as select '{quoted}'::jsonb as j;
create temp table bye on commit drop as
  select 'accounts' as kind, id::text from auth.users where not (select j -> 'accounts' from keep) ? id::text
  union all select 'dogs', id from public.dogs where not (select j -> 'dogs' from keep) ? id
  union all select 'photos', id from public.dog_photos where not (select j -> 'photos' from keep) ? id;
do $$ begin
  -- More than a few, and more than a fifth: that is a data loss, not people deleting.
  if exists (select 1 from (values ('accounts', (select count(*) from auth.users)),
      ('dogs', (select count(*) from public.dogs))) t (kind, n)
      where (select count(*) from bye where bye.kind = t.kind) > greatest(3, t.n / 5)) then
    raise exception 'this list lacks too many accounts or dogs: it is from after the trouble, take an earlier one';
  end if;
  perform public.erase_dog(id, false) from bye where kind = 'dogs';
  -- Its owner had chosen another main photo first. We don't know which: the oldest one left,
  -- without the small picture in the row, which still shows the deleted one.
  update public.dogs d set photo_base64 = null, primary_photo_id = (
      select p.id from public.dog_photos p where p.dog_id = d.id and p.type is distinct from 'learned'
        and p.id not in (select id from bye where kind = 'photos') order by p.created_at, p.id limit 1)
    where d.primary_photo_id in (select id from bye where kind = 'photos');
  delete from public.dog_photos p using bye where kind = 'photos' and p.id = bye.id;
  delete from auth.users u using bye where kind = 'accounts' and u.id::text = bye.id;
  delete from public.push_queue;
end $$;
select json_build_object('accounts', coalesce(json_agg(id) filter (where kind = 'accounts'), '[]'),
  'dogs', coalesce(json_agg(id) filter (where kind = 'dogs'), '[]'),
  'photos', coalesce(json_agg(id) filter (where kind = 'photos'), '[]')) from bye;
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
    for _ in range(3):
        try:
            with urllib.request.urlopen(req, timeout=60):  # noqa: S310
                return True
        except urllib.error.HTTPError as e:
            if e.code < 500 and e.code != 429:
                return False
        except OSError:
            pass
    return False


def owners_sql(objs: list[dict]) -> str:
    """The uploads belong to nobody; the rules let owners delete their own photos."""
    rows = json.dumps([{k: o[k] for k in ("bucket", "name", "owner")} for o in objs if o.get("owner")])
    return ("update storage.objects s set owner_id = o.owner from jsonb_to_recordset('" + rows.replace("'", "''")
            + "'::jsonb) as o(bucket text, name text, owner text) where s.bucket_id = o.bucket and s.name = o.name;")


def main(argv: list[str]) -> int:
    go_on = "--go-on" in argv
    argv = [a for a in argv if a != "--go-on"]
    if len(argv) != 3:
        sys.exit(__doc__)
    new, copy, ids = (pathlib.Path(a).resolve() for a in argv)
    refuse_live(new)
    if not (copy / "meta.json").exists():
        raise SystemExit("not a good copy")
    again = again_sql(json.loads(ids.read_text()))
    with tempfile.TemporaryDirectory(dir=f"/run/user/{os.getuid()}") as d:
        conf = pathlib.Path(d)
        b.write_service(conf, (new / "db-url").read_text())
        if not go_on:
            psql(conf, copy, "sh /tool/load_rows.sh /out/db.dump")
            b.say("rows loaded")
        memo = copy.parent.parent / f"deleted-again-{copy.name}.json"
        out = json.loads(psql(conf, copy, "psql -XqAt -v ON_ERROR_STOP=1 -f -", again).splitlines()[-1])
        if memo.exists():  # --go-on: what the first run deleted counts too
            out = {k: sorted({*v, *json.loads(memo.read_text())[k]}) for k, v in out.items()}
        memo.write_text(json.dumps(out))
        b.say("deleted again:", {k: len(v) for k, v in out.items()})
        gone = {i for v in out.values() for i in v}
        objs = [json.loads(x) for x in (copy / "photos.jsonl").read_text().splitlines()]
        objs = [o for o in objs if wanted(o, gone) and b.photo_file(o).exists()]
        url, key = ((new / f).read_text().strip().rstrip("/") for f in ("url", "service-key"))
        with concurrent.futures.ThreadPoolExecutor(3) as ex:
            ok = list(ex.map(lambda o: upload(url, key, o), objs))
        psql(conf, copy, "psql -XqAt -v ON_ERROR_STOP=1 -f -", owners_sql(objs))
    b.say(f"photos: {sum(ok)} of {len(objs)} uploaded")
    if not all(ok):
        b.say("NOT DONE: run it again with --go-on")
        return 1
    memo.unlink()
    b.say("done")
    return 0


if __name__ == "__main__":
    os.umask(0o077)
    sys.exit(main(sys.argv[1:]))
