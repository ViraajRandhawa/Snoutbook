#!/usr/bin/env bash
# Taps a notification on an iPhone simulator, with the app in the background and
# with it closed, and checks that the app is told which dog it is about.
# Usage: ios-tap.sh   (from the repo root, on macOS). Started by ios-tap.yml.
set -uo pipefail
APP=com.snoutbook.app
WORK=$(mktemp -d)
cp .github/ios-tap/* "$WORK"

(cd app && flutter build ios --simulator --debug -t integration_test/tapped_push_app.dart) || exit 1
UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devs = [d for rt, ds in json.load(sys.stdin)["devices"].items() if "iOS" in rt for d in ds]
print(next(d["udid"] for d in devs if d["name"].startswith("iPhone")))')
xcrun simctl boot "$UDID" 2>/dev/null
xcrun simctl bootstatus "$UDID" -b >/dev/null
xcrun simctl install "$UDID" app/build/ios/iphonesimulator/Runner.app || exit 1

cd "$WORK" || exit 1
ruby -e 'require "xcodeproj"' 2>/dev/null || gem install xcodeproj --no-document
ruby project.rb . || exit 1
TEST=(-project Tap.xcodeproj -scheme Tap -destination "id=$UDID" -derivedDataPath build)
xcodebuild build-for-testing "${TEST[@]}" CODE_SIGNING_ALLOWED=NO -quiet || exit 1

# What ai-service/app/admin/supa/push.py sends.
echo '{"aps": {"alert": {"title": "Someone met Bruno", "body": "Test"}, "sound": "default", "thread-id": "test"}, "type": "test", "dogId": "d1"}' > push.json

taps() { cat "$(xcrun simctl get_app_container "$UDID" "$APP" data)/Documents/taps.txt"; }
person() {
  xcodebuild test-without-building "${TEST[@]}" -only-testing:"Tap/TapTests/$1" > "$1.log" 2>&1 && return
  grep -E "error:" "$1.log" | cut -c1-400 | head -5
  echo "::error::$1 did not get to the end"
  exit 1
}

FAILED=0
person testAllow
( while true; do xcrun simctl push "$UDID" "$APP" push.json >/dev/null 2>&1; sleep 15; done ) & SENDER=$!
trap 'kill $SENDER' EXIT
for way in testBackground testClosed; do
  person "$way"
  # The last thing the app wrote down has to be this tap.
  if taps | tail -1 | grep -q '^tap .*"dogId":"d1"'; then
    echo "$way: the app was told about the dog"
  else
    echo "::error::$way: the app opened, but was not told which dog"
    FAILED=1
  fi
done
echo "--- what the app wrote down"
taps
exit $FAILED
