#!/usr/bin/env bash
# Starts what the app talks to, on the runner itself: a local Supabase (the
# CLI's native runtime, because Apple-silicon runners have no Docker) with this
# branch's migrations, the ai-service from this branch (ai_server.py), and the
# made-up people and dogs (world.py).
# Usage: stack.sh <state-dir>   (repo root, macOS arm64; supabase on PATH)
# Writes <state-dir>/env.sh (the addresses) and world.json (who there is).
set -euo pipefail
DIR=$(mkdir -p "$1" && cd "$1" && pwd)
export SUPABASE_EXPERIMENTAL_STACK_ENABLED=1 SUPABASE_TELEMETRY_DISABLED=1 DO_NOT_TRACK=1
export SUPABASE_AUTH_EXTERNAL_APPLE_SECRET=not-used-here
AI_PORT=8610

say() { echo "stack: $(date +%T) $*"; }

python3 -m venv "$DIR/venv"
"$DIR/venv/bin/pip" install -q -r ai-service/requirements.txt >"$DIR/pip.log" 2>&1 & PIP=$!

# A copy, so that nothing here changes the checkout. The live project has
# Realtime (the app's lists follow it); config.toml has it off for db.yml.
mkdir -p "$DIR/project"
cp -R supabase "$DIR/project/"
python3 - "$DIR/project/supabase/config.toml" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
on = s.replace("[realtime]\nenabled = false", "[realtime]\nenabled = true")
assert on != s, "config.toml: no [realtime] enabled = false to turn on"
open(p, "w").write(on)
PY
sb() { supabase --workdir "$DIR/project" "$@"; }

say "starting supabase"
sb stack start --runtime native -x studio,analytics,functions,pooler
say "supabase is up"
sb stack status --output-format json >"$DIR/status.json"
python3 - "$DIR" <<'PY'
import json, os, shlex, sys
d = sys.argv[1]
env = json.load(open(f"{d}/status.json"))["env"]
print("stack: status has", sorted(env))
keep = ("API_URL", "DB_URL", "MAILPIT_URL", "PUBLISHABLE_KEY", "ANON_KEY", "SERVICE_ROLE_KEY")
with open(f"{d}/env.tmp", "w") as f:
    for k in keep:
        f.write(f"export SIM_{k}={shlex.quote(env[k])}\n")
    f.write("export SIM_AI_URL=http://127.0.0.1:8610\n")
os.rename(f"{d}/env.tmp", f"{d}/env.sh")
for name, key in (("db-url", "DB_URL"), ("service-key", "SERVICE_ROLE_KEY")):
    with open(f"{d}/{name}", "w") as f:
        f.write(env[key])
PY
. "$DIR/env.sh"
. .github/scripts/ios-sim/local-key.sh
[ "$SIM_PUBLISHABLE_KEY" = "$LOCAL_PUBLISHABLE_KEY" ] ||
  { echo "::error::the CLI's local publishable key changed: update local-key.sh"; exit 1; }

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
say "ai-service is up"
"$DIR/venv/bin/python" .github/scripts/ios-sim/world.py "$DIR" || { tail -40 "$DIR/ai.log"; exit 1; }
say "ready"
