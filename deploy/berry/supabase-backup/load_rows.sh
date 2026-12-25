#!/bin/sh
# Load the rows of a copy into a new project that already has our migrations.
# Usage, with PGHOST, PGUSER=postgres, PGDATABASE and PGPASSWORD (or PGSERVICE) set:
#   load_rows.sh db.dump
# The project must stand at the copy's last migration: the rows replace everything in the
# public tables, so a setting that a newer migration added would be lost. Run newer
# migrations afterwards.
# One transaction: all rows or none. Triggers and foreign keys rest meanwhile, so nobody
# gets a welcome mail or a push for a row that is only coming back.
# Left out: storage (the uploads make those rows), and what the platform keeps itself.
# The rows go straight from the copy into the database, never into a file.
set -eu
umask 077
dump=$1
stop() { echo "ERROR: $1" >&2; exit 1; }

there=$(psql -XAtc 'select max(version) from supabase_migrations.schema_migrations')
copy=$(pg_restore --data-only -n supabase_migrations -t schema_migrations -f - "$dump" \
  | grep -oE '^[0-9]{14}' | sort | tail -n 1)
[ -n "$copy" ] && [ "$there" = "$copy" ] || stop "the copy stands at migration $copy, this project at $there"
[ "$(psql -XAtc 'select count(*) from auth.users')" = 0 ] || stop "this project already has accounts"

list=$(mktemp)
trap 'rm -f "$list"' EXIT
pg_restore -l "$dump" | grep -E ' (TABLE DATA|SEQUENCE SET) public | TABLE DATA auth ' \
  | grep -vE ' auth schema_migrations ' > "$list"
# Without the commit at the end nothing is kept, and a failed pg_restore never gets there.
said=$({
  echo 'begin; set local session_replication_role = replica;'
  echo "do \$\$ begin execute (select 'truncate ' || string_agg(format('%I.%I', schemaname, tablename), ', ')
        from pg_tables where schemaname = 'public'); end \$\$;"
  pg_restore --data-only -L "$list" -f - "$dump" && printf 'commit;\n\\echo all rows loaded\n'
} | psql -XqAt -v ON_ERROR_STOP=1 | tail -n 1)
[ "$said" = "all rows loaded" ] || stop "nothing was loaded"
