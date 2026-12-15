#!/usr/bin/env python3
"""List, or apply, the migrations in supabase/migrations that the live
database doesn't have yet. Run by .github/workflows/db-push.yml.

Why not `supabase db push`: that matches files to the live history by
version (the timestamp in the file name). Most of the live history was
applied by hand through the Supabase dashboard and connector, which record
the time of applying as the version, so almost no versions line up and
`db push` would refuse, or try to apply everything again. The names do line
up, so this matches by name.

  SUPABASE_DB_URL=postgresql://... python3 tools/db_push.py          # list only
  SUPABASE_DB_URL=postgresql://... python3 tools/db_push.py --apply  # apply

It stops without changing anything when the live history holds a name that
no file here has: the branch is behind the database, and applying from it
could undo newer work. Each file is applied in its own transaction together
with its history row, with psql, so a failing file leaves nothing behind and
stops the run.
"""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
from pathlib import Path

FILE = re.compile(r"^(\d{14})_([a-z0-9_]+)\.sql$")

# Live names that differ from their file's name. Each was checked by hand.
ALIASES = {
    # applied as map_pins_cell_c_collation on 2026-12-10
    "map_pins_cell_collation": "map_pins_cell_c_collation",
}


def local_migrations(folder: Path) -> list[tuple[str, str, Path]]:
    found = []
    for path in sorted(folder.glob("*.sql")):
        m = FILE.match(path.name)
        if not m:
            raise SystemExit(f"unexpected file name: {path.name}")
        found.append((m.group(1), m.group(2), path))
    names = [n for _, n, _ in found]
    dupes = {n for n in names if names.count(n) > 1}
    if dupes:
        raise SystemExit(f"two files share a name: {', '.join(sorted(dupes))}")
    return found


def plan(local: list[tuple[str, str, Path]], live: list[tuple[str, str]]):
    """Returns (pending, unknown_live, out_of_order).

    pending: local files whose name (or alias) is not in the live history.
    unknown_live: live names that no local file has.
    out_of_order: pending files that sort before the newest applied file.
    """
    live_names = {name for _, name in live}
    known = set()
    pending = []
    applied_versions = []
    for version, name, path in local:
        # A file is live under its own name or its alias (the local stack
        # records the file name; production recorded the alias).
        hits = {name, ALIASES.get(name, name)} & live_names
        if hits:
            known |= hits
            applied_versions.append(version)
        else:
            pending.append((version, name, path))
    unknown_live = sorted(live_names - known)
    newest = max(applied_versions, default="")
    out_of_order = [p for p in pending if p[0] < newest]
    return pending, unknown_live, out_of_order


def psql(url: str, *args: str, stdin: str | None = None) -> str:
    out = subprocess.run(
        ["psql", url, "-X", "-v", "ON_ERROR_STOP=1", *args],
        input=stdin, capture_output=True, text=True,
    )
    if out.returncode != 0:
        sys.stderr.write(out.stderr)
        raise SystemExit(out.returncode)
    return out.stdout


def live_history(url: str) -> list[tuple[str, str]]:
    rows = psql(url, "-At", "-F", "\t", "-c",
                "select version, coalesce(name, '') from supabase_migrations.schema_migrations order by version")
    return [tuple(line.split("\t", 1)) for line in rows.splitlines() if line]


def apply_one(url: str, version: str, name: str, path: Path) -> None:
    # version and name come from FILE, so they hold only digits, a-z and _.
    script = (
        "begin;\n"
        f"\\i {path.resolve()}\n"
        "insert into supabase_migrations.schema_migrations (version, name) "
        f"values ('{version}', '{name}');\n"
        "commit;\n"
    )
    psql(url, "-q", stdin=script)


def summary(lines: list[str]) -> None:
    print("\n".join(lines))
    target = os.environ.get("GITHUB_STEP_SUMMARY")
    if target:
        with open(target, "a") as f:
            f.write("\n".join(lines) + "\n")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--apply", action="store_true")
    ap.add_argument("--migrations", default="supabase/migrations")
    args = ap.parse_args()

    url = os.environ.get("SUPABASE_DB_URL", "")
    if not url:
        raise SystemExit("SUPABASE_DB_URL is not set")

    local = local_migrations(Path(args.migrations))
    live = live_history(url)
    pending, unknown, out_of_order = plan(local, live)

    lines = [f"Live history: {len(live)} migrations. Files here: {len(local)}."]
    if unknown:
        lines.append("The live database has migrations this branch doesn't: "
                     + ", ".join(unknown))
        lines.append("Nothing was applied. Run this from the branch that has them.")
        summary(lines)
        return 1
    if not pending:
        lines.append("Nothing to apply: the live database has every migration here.")
        summary(lines)
        return 0
    lines.append("Not live yet:")
    lines += [f"- {v}_{n}" for v, n, _ in pending]
    if out_of_order:
        lines.append("Note: these sort before migrations that are already live: "
                     + ", ".join(f"{v}_{n}" for v, n, _ in out_of_order))
    if not args.apply:
        lines.append("Listed only. Run again with apply on to put them live.")
        summary(lines)
        return 0
    summary(lines)
    for version, name, path in pending:
        print(f"applying {version}_{name} ...", flush=True)
        apply_one(url, version, name, path)
    summary([f"Applied {len(pending)} migration(s)."])
    return 0


if __name__ == "__main__":
    sys.exit(main())
