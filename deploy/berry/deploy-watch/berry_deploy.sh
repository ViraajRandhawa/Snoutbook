#!/usr/bin/env bash
# berry's half of the "Berry deploy" workflow (.github/workflows/berry-deploy.yml).
#
# Nothing reaches into berry. The workflow only moves the annotated tag
# `berry-live` on GitHub; this script, run every 5 minutes by
# snoutbook-deploy.timer, reads that tag with a plain `git ls-remote` (the
# repo is public: no token on berry, no runner, no open port) and, when it has
# moved, builds and starts that commit the same way as by hand:
# deploy/berry/install.sh, then `berry up snoutbook`.
#
# A deploy happens once per tag object, so re-running the workflow on the same
# commit deploys it again, and a failed deploy is not retried on its own.
# It refuses a commit that isn't on main or a build/ branch.
set -euo pipefail

REPO_URL=${REPO_URL:-https://github.com/viraaj-randhawa/Snoutbook.git}
TAG=berry-live
CHECKOUT=${CHECKOUT:-$HOME/snoutbook-deploy}
STATE=${STATE:-$HOME/.local/state/snoutbook-deploy}
MIN_AVAIL_KB=${MIN_AVAIL_KB:-1887437}   # 1.8 GB, install.sh's rule for a build
VPING=${VPING:-$HOME/agent-teams/bin/vping}
BERRY=${BERRY:-$(command -v berry || echo "$HOME/bin/berry")}

mkdir -p "$STATE"
exec 9>"$STATE/lock"
flock -n 9 || exit 0   # a deploy is already running

say() { echo "$*"; [ -x "$VPING" ] && "$VPING" question "Snoutbook berry deploy: $*" "journalctl --user -u snoutbook-deploy -n 50" >/dev/null 2>&1 || true; }

request=$(git ls-remote "$REPO_URL" "refs/tags/$TAG" | cut -f1)
[ -n "$request" ] || exit 0
[ "$request" = "$(cat "$STATE/done" 2>/dev/null || true)" ] && exit 0
[ "$request" = "$(cat "$STATE/failed" 2>/dev/null || true)" ] && exit 0

avail=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
if [ "$avail" -lt "$MIN_AVAIL_KB" ]; then
  echo "only ${avail} kB available, waiting for the next run"
  exit 0
fi

fail() { echo "$request" > "$STATE/failed"; say "failed: $*"; exit 1; }

[ -d "$CHECKOUT/.git" ] || git clone --quiet --no-checkout "$REPO_URL" "$CHECKOUT"
git -C "$CHECKOUT" fetch --quiet --force --prune origin \
  "+refs/tags/$TAG:refs/tags/$TAG" \
  '+refs/heads/main:refs/remotes/origin/main' \
  '+refs/heads/build/*:refs/remotes/origin/build/*'
[ "$(git -C "$CHECKOUT" rev-parse "refs/tags/$TAG")" = "$request" ] || exit 0  # moved again meanwhile
commit=$(git -C "$CHECKOUT" rev-parse "refs/tags/$TAG^{commit}")
git -C "$CHECKOUT" branch -r --contains "$commit" | grep -qE '^ *origin/(main|build/)' \
  || fail "$commit is not on main or a build/ branch"

git -C "$CHECKOUT" checkout --quiet --force --detach "$commit"
say "deploying ${commit:0:7}"
"$CHECKOUT/deploy/berry/install.sh" || fail "install.sh failed for ${commit:0:7}"
"$BERRY" up snoutbook || fail "berry up snoutbook failed for ${commit:0:7}"

for _ in $(seq 60); do
  health=$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{end}}' snoutbook-ai 2>/dev/null || true)
  if [ "$health" = healthy ]; then
    echo "$request" > "$STATE/done"
    say "${commit:0:7} is live and healthy"
    exit 0
  fi
  sleep 10
done
fail "${commit:0:7} started but wasn't healthy after 10 minutes (docker logs snoutbook-ai)"
