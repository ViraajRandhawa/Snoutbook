#!/usr/bin/env bash
# Takes the website's pictures of the app (site/img/shots) on an iPhone
# simulator: runs integration_test/site_shots_test.dart and saves a
# `xcrun simctl io screenshot` each time the test prints `SITE:SHOT <name>`.
# Usage: site-shots.sh <out-dir>   (from the repo root, on macOS; env:
# BUNDLE_ID, APP_ENV). Started by ios-testflight.yml when `shots` is on.
set -uo pipefail
OUT=$(python3 -c 'import os,sys; print(os.path.abspath(sys.argv[1]))' "$1"); mkdir -p "$OUT"
BUNDLE_ID=${BUNDLE_ID:-com.snoutbook.app}

# The newest iPhone Pro the runner has (the site shows a 6.3" phone), else
# any iPhone. Names, not ids: the runner image decides what exists.
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
devs = [d for rt, ds in json.load(sys.stdin)["devices"].items() if "iOS" in rt for d in ds]
def rank(d):
    m = re.match(r"iPhone (\d+)( Pro)?$", d["name"])
    return (bool(m), bool(m and m.group(2)), int(m.group(1)) if m else 0)
devs = [d for d in devs if d["name"].startswith("iPhone")]
print(max(devs, key=rank)["udid"] if devs else "")')
[ -n "$UDID" ] || { echo "::error::no iPhone simulator on this runner"; exit 1; }
echo "site-shots: $(xcrun simctl list devices | grep "$UDID")"
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null
# A tidy status bar, as Apple's own screenshots have it.
xcrun simctl status_bar "$UDID" override --time 9:41 --dataNetwork wifi --wifiMode active \
  --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100 || true
xcrun simctl location "$UDID" set 28.6293,77.2335 || true   # Bengali Market, as in the test
xcrun simctl ui "$UDID" appearance light || true

# Tells the app that what it asked for is done: it waits for this file in
# path_provider's temporary folder, which on iOS is Library/Caches, not tmp
# (build 2462 answered in tmp only, so every wait ran its 30 s out and the
# test failed after the last picture). Both, in case that ever changes.
answer() {
  local key=${1##*SITE:} dir sub
  key=${key//$'\r'/}; key=${key//[^A-Za-z0-9_-]/_}
  dir=$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data 2>/dev/null) || {
    echo "site-shots: could not answer $key"; return; }
  for sub in Library/Caches tmp; do mkdir -p "$dir/$sub" && touch "$dir/$sub/site-$key"; done
}

cd app
flutter pub get >/dev/null
# The map asks iOS for location (myLocationEnabled), and that dialog covered
# 13 of build 2462's 16 pictures: a grant before the app exists does nothing.
# So install the same test build first and grant then; flutter drive installs
# over it, and iOS keeps an app's permissions across an update.
flutter build ios --simulator --debug --target=integration_test/site_shots_test.dart \
  --dart-define=ENV="${APP_ENV:-dev}" 2>&1 | tail -5
xcrun simctl install "$UDID" build/ios/iphonesimulator/Runner.app &&
  xcrun simctl privacy "$UDID" grant location "$BUNDLE_ID" &&
  echo "site-shots: location granted to $BUNDLE_ID" ||
  echo "::warning::could not grant location; the map's dialog may cover the pictures"
# Cap the run so a hang ends with the log and pictures uploaded; macOS has
# GNU timeout only as gtimeout, when coreutils is there at all.
CAP=$(command -v timeout || command -v gtimeout || true)
${CAP:+$CAP 30m} flutter drive --driver=test_driver/integration_test.dart \
  --target=integration_test/site_shots_test.dart -d "$UDID" \
  --dart-define=ENV="${APP_ENV:-dev}" 2>&1 | tee "$OUT/drive.log" | while IFS= read -r line; do
  case "$line" in
    *"SITE:SHOT "*)
      name=${line##*SITE:SHOT }; name=${name//[^A-Za-z0-9_-]/}
      xcrun simctl io "$UDID" screenshot --type=png "$OUT/$name.png" </dev/null >/dev/null 2>&1 &&
        echo "site-shots: shot $name"
      answer "$line" ;;
    *"SITE:NIGHT on"*) xcrun simctl ui "$UDID" appearance dark </dev/null; answer "$line" ;;
    *"SITE:NIGHT off"*) xcrun simctl ui "$UDID" appearance light </dev/null; answer "$line" ;;
  esac
done
rc=${PIPESTATUS[0]}
# A picture asked for and never saved fails the step, so it can't pass empty.
missing=
while IFS= read -r line; do
  name=${line##*SITE:SHOT }; name=${name//[^A-Za-z0-9_-]/}
  [ -s "$OUT/$name.png" ] || missing="$missing $name"
done < <(grep -a 'SITE:SHOT ' "$OUT/drive.log")
if [ -n "$missing" ]; then
  echo "::error::site pictures missing or empty:$missing"
  [ "$rc" -ne 0 ] || rc=1
fi
[ "$rc" -eq 124 ] && echo "::error::flutter drive did not finish in 30 minutes"
ls -la "$OUT"
exit "$rc"
