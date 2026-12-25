#!/usr/bin/env bash
# Starts what the app talks to, on the runner itself: a local Supabase (the
# CLI's native runtime, because Apple-silicon runners have no Docker) with this
# branch's migrations, and the ai-service from this branch (ai_server.py).
# Usage: stack.sh <state-dir>   (repo root, macOS arm64; supabase on PATH)
# Writes <state-dir>/env.sh: the local addresses and this run's throwaway keys.
set -euo pipefail
DIR=$(mkdir -p "$1" && cd "$1" && pwd)
export SUPABASE_EXPERIMENTAL_STACK_ENABLED=1 SUPABASE_TELEMETRY_DISABLED=1 DO_NOT_TRACK=1
export SUPABASE_AUTH_EXTERNAL_APPLE_SECRET=not-used-here
AI_PORT=8610

say() { echo "stack: $(date +%T) $*"; }

python3.11 -m venv "$DIR/venv"
"$DIR/venv/bin/pip" install -q -r ai-service/requirements.txt >"$DIR/pip.log" 2>&1 & PIP=$!

say "starting supabase"
supabase stack start --runtime native -x studio,analytics,realtime,functions,pooler
say "supabase is up"
supabase stack status --output-format json >"$DIR/status.json"
python3 - "$DIR" <<'PY'
import json, os, shlex, sys
d = sys.argv[1]
env = json.load(open(f"{d}/status.json"))["env"]
print("stack: status has", sorted(env))
keep = ("API_URL", "DB_URL", "MAILPIT_URL", "PUBLISHABLE_KEY", "ANON_KEY", "SERVICE_ROLE_KEY")
with open(f"{d}/env.sh", "w") as f:
    for k in keep:
        f.write(f"export SIM_{k}={shlex.quote(env[k])}\n")
for name, key in (("db-url", "DB_URL"), ("service-key", "SERVICE_ROLE_KEY")):
    with open(f"{d}/{name}", "w") as f:
        f.write(env[key])
PY
. "$DIR/env.sh"
say "migrations: $(ls supabase/migrations/*.sql | wc -l | tr -d ' ') files, applied: $(supabase migration list --local 2>&1 | grep -cE '^ *[0-9]{14}' || true)"

wait $PIP || { cat "$DIR/pip.log"; exit 1; }
say "python packages are in"
(
  cd ai-service
  ENV=dev BACKEND=supabase AUTH_ENABLED=true STUB_PIPELINE=false AI_PORT=$AI_PORT \
    SUPABASE_URL="$SIM_API_URL" SUPABASE_DB_URL_FILE="$DIR/db-url" \
    SUPABASE_SERVICE_KEY_FILE="$DIR/service-key" \
    ACTIVE_DETECTOR=sim-detector ACTIVE_EMBEDDER=sim-embedder ACTIVE_BREED=sim-breed \
    ACTIVE_NSFW=nsfw-stub PIPELINE_VERSION=sim-1 \
    nohup "$DIR/venv/bin/python" ../.github/scripts/ios-sim/ai_server.py >"$DIR/ai.log" 2>&1 &
)
for _ in $(seq 60); do
  curl -fsS -m 2 "http://127.0.0.1:$AI_PORT/v1/healthz" >/dev/null 2>&1 && break
  sleep 0.5
done
curl -fsS -m 5 "http://127.0.0.1:$AI_PORT/v1/healthz" || { tail -40 "$DIR/ai.log"; exit 1; }
echo
echo "export SIM_AI_URL=http://127.0.0.1:$AI_PORT" >>"$DIR/env.sh"
say "ai-service is up"
