#!/bin/sh
# Load the rows of a copy into a project that already has our migrations (README.md).
# Usage, with PGHOST, PGUSER=postgres, PGDATABASE and PGPASSWORD (or PGSERVICE) set:
#   load_rows.sh db.dump
# One transaction: all rows or none. Triggers and foreign keys rest meanwhile, so nobody
# gets a welcome mail or a push for a row that is only coming back.
# Left out: storage (the uploads make those rows), and what the platform keeps itself.
set -eu
dump=$1
list=$(mktemp)
trap 'rm -f "$list" "$list.sql"' EXIT
pg_restore -l "$dump" | grep -E ' (TABLE DATA|SEQUENCE SET) public | TABLE DATA auth ' \
  | grep -vE ' auth schema_migrations ' > "$list"
[ "$(psql -XAtc 'select count(*) from auth.users')" = 0 ] || { echo "ERROR: this project already has accounts" >&2; exit 1; }
{
  echo 'begin; set local session_replication_role = replica;'
  # The migrations put a few rows of settings in; the copy has the current ones.
  echo "do \$\$ begin execute (select 'truncate ' || string_agg(format('%I.%I', schemaname, tablename), ', ')
        from pg_tables where schemaname = 'public'); end \$\$;"
  pg_restore --data-only -L "$list" -f - "$dump"
  echo 'commit;'
} > "$list.sql"
psql -Xq -v ON_ERROR_STOP=1 -f "$list.sql" > /dev/null
