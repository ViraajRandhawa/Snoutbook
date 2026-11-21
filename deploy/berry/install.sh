#!/usr/bin/env bash
# Build the berry image from this checkout and install the stack definition
# (ADR-0032). Heavy disk work: run it only while the idle gate says idle and
# `agent-team status` shows >= 1.8 GB available. It takes the berry heavy lock
# and refuses to start at load >= 8.
#
#   deploy/berry/install.sh            build + install definitions
#   deploy/berry/install.sh --no-build install definitions only
set -euo pipefail

REPO=$(cd "$(dirname "$0")/../.." && pwd)
DEST=/srv/docker/snoutbook
BUILD=1
[ "${1:-}" = --no-build ] && BUILD=0

load=$(cut -d' ' -f1 /proc/loadavg)
awk -v l="$load" 'BEGIN{exit !(l < 8)}' || { echo "load $load >= 8, not now" >&2; exit 1; }

if [ "$BUILD" = 1 ]; then
  sha=$(git -C "$REPO" rev-parse --short HEAD)
  [ -z "$(git -C "$REPO" status --porcelain ai-service)" ] || { echo "ai-service has uncommitted changes" >&2; exit 1; }
  flock /run/lock/berry-heavy.lock \
    docker build --pull=false -t "snoutbook-ai:$sha" -t snoutbook-ai:current "$REPO/ai-service"
fi

mkdir -p "$DEST"
for f in compose.yaml; do
  [ -f "$DEST/$f" ] && cp -a "$DEST/$f" "$DEST/$f.bak-$(date +%Y%m%d-%H%M%S)"
  cp "$REPO/deploy/berry/$f" "$DEST/$f"
done
[ -f "$DEST/models.env" ] && cp -a "$DEST/models.env" "$DEST/models.env.bak-$(date +%Y%m%d-%H%M%S)"
cp "$REPO/ai-service/models.env" "$DEST/models.env"
[ -e "$DEST/.env" ] || ln -s ../.env "$DEST/.env"
echo "installed into $DEST; start with: berry up snoutbook"
