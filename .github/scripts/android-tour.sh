#!/usr/bin/env bash
# Runs integration_test/android_tour_test.dart on the running emulator and
# takes a screencap each time the test prints `TOUR:SHOT <name>`.
# Usage: android-tour.sh <out-dir>   (run from the repo root, emulator booted)
# store-shots.yml runs it for the Google Play pictures: TOUR_TEST names the
# test, TOUR_TAG=SITE is the word that test prints, and TOUR_PHOTOS is a folder
# of dog photos it asks for with `SITE:PHOTOS`. The status bar is then tidied.
set -uo pipefail
OUT=$(realpath -m "$1"); mkdir -p "$OUT"
PKG=com.snoutbook.app
TAG=${TOUR_TAG:-TOUR}
PHOTOS=${TOUR_PHOTOS:+$PWD/$TOUR_PHOTOS}

adb shell settings put system screen_off_timeout 1800000 || true
adb shell cmd uimode night no || true
# No "isn't responding" / crash dialogs from other apps on the slow emulator.
adb shell settings put global hide_error_dialogs 1 || true
if [ -n "$PHOTOS" ]; then
  adb emu geo fix 77.2335 28.6293 || true   # Bengali Market, as in the test
  adb push "$PHOTOS" /data/local/tmp/shots-photos >/dev/null
else
  adb emu geo fix 77.6412 12.9716 || true   # longitude first
fi

# Android's own demo mode: a full battery, wifi and signal, no notifications,
# as Google Play asks for in store pictures.
tidy_bar() {
  local demo="am broadcast -a com.android.systemui.demo -e command"
  adb shell "settings put global sysui_demo_allowed 1
    $demo enter
    $demo clock -e hhmm 0941
    $demo battery -e level 100 -e plugged false
    $demo network -e wifi show -e level 4 -e fully true
    $demo network -e mobile show -e datatype none -e level 4 -e fully true
    $demo notifications -e visible false" </dev/null >/dev/null
  # TEMP: which data type shows no "3G"
  for t in not dis 4g 5g lte; do
    adb shell "$demo network -e mobile show -e datatype $t -e level 4 -e fully true" </dev/null >/dev/null
    sleep 2; adb exec-out screencap -p </dev/null > "$OUT/probe-$t.png"
  done
}

# Grant camera + location as soon as flutter drive has installed the app, so
# the tour shows the screens and not the permission prompts.
(
  for _ in $(seq 600); do
    adb shell pm list packages 2>/dev/null | grep -q "package:$PKG$" && break
    sleep 1
  done
  for p in CAMERA ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION; do
    adb shell pm grant "$PKG" "android.permission.$p" || true
  done
  echo "tour: permissions granted"
) &

# The focused window, for the log (`dumpsys window` also lists displays
# whose focus is null, so take the first real one).
focus() {
  adb shell dumpsys window </dev/null 2>/dev/null |
    grep -m1 -oE 'mCurrentFocus=Window\{[^}]*\}' || echo "unknown"
}

# A system "isn't responding" or crash dialog, if one is on screen, e.g.
# `Window{fcc5477 u0 Application Not Responding: com.google.android.apps.messaging}`.
system_dialog() {
  adb shell dumpsys window windows </dev/null 2>/dev/null |
    grep -m1 -oE 'Window\{[^}]*(Application Not Responding|Application Error)[^}]*\}'
}

# The slow emulator often shows another app's "isn't responding" or crash
# dialog over ours. It covers the pictures and takes a Back meant for the app:
# #63's tour failed "Back did not close the dog page" because its Back closed
# "Messages isn't responding". Back on such a dialog means Wait. #99's tour
# had one that stayed through ten Backs, so a dialog that is still there after
# three has its app stopped.
clear_dialogs() {
  local d i pkg
  for i in $(seq 10); do
    d=$(system_dialog) || return 0
    [ -n "$d" ] || return 0
    echo "tour: closing a system dialog: $d"
    pkg=${d##*: }; pkg=${pkg%\}}
    if [ "$i" -gt 3 ] && [ "$pkg" != "$PKG" ]; then
      adb shell am force-stop "$pkg" </dev/null
    else
      adb shell input keyevent 4 </dev/null
    fi
    sleep 1
  done
}

# Tells the app that what it asked for is done (it waits for this file).
answer() {
  local key=${1##*"$TAG":}
  key=${key//$'\r'/}
  key=${key//[^A-Za-z0-9_-]/_}
  adb shell "run-as $PKG sh -c 'mkdir -p cache && touch cache/${TAG,,}-$key'" </dev/null ||
    echo "tour: could not answer $key"
}

cd app
flutter pub get >/dev/null
# The tour itself takes a few minutes. Cap the run so a hang ends with the
# log, logcat and pictures uploaded rather than the job timing out silently.
timeout --foreground 25m flutter drive --driver=test_driver/android_tour.dart \
  --target="integration_test/${TOUR_TEST:-android_tour_test.dart}" \
  --use-application-binary=build/app/outputs/flutter-apk/app-debug.apk 2>&1 | tee "$OUT/drive.log" | while IFS= read -r line; do
  case "$line" in
    *"$TAG:SHOT "*)
      name=${line##*"$TAG:SHOT "}; name=${name//[^A-Za-z0-9_-]/}
      clear_dialogs
      adb exec-out screencap -p </dev/null > "$OUT/$name.png" && echo "tour: shot $name"
      answer "$line" ;;
    *"$TAG:PHOTOS"*)
      adb shell "run-as $PKG mkdir -p cache/shots-photos && cd /data/local/tmp/shots-photos &&
        tar -c *.jpg | run-as $PKG tar -x -C cache/shots-photos" </dev/null ||
        echo "::error::could not give the app its photos"
      tidy_bar
      answer "$line" ;;
    *"$TAG:GRANT location"*) answer "$line" ;;   # granted above
    *"$TAG:NIGHT on"*) adb shell cmd uimode night yes </dev/null; answer "$line" ;;
    *"$TAG:NIGHT off"*) adb shell cmd uimode night no </dev/null; answer "$line" ;;
    *"$TAG:BACK"*)
      clear_dialogs
      echo "tour: BACK to $(focus)"
      adb shell input keyevent 4 </dev/null; answer "$line" ;;
  esac
done
rc=${PIPESTATUS[0]}
# A picture that was asked for and never came is a failed tour: without this,
# a swallowed request looks like a pass.
missing=
while IFS= read -r line; do
  name=${line##*"$TAG:SHOT "}; name=${name//[^A-Za-z0-9_-]/}
  [ -s "$OUT/$name.png" ] || missing="$missing $name"
done < <(grep -a "$TAG:SHOT " "$OUT/drive.log")
if [ -n "$missing" ]; then
  echo "::error::tour pictures missing or empty:$missing"
  [ "$rc" -ne 0 ] || rc=1
fi
[ "$rc" -eq 124 ] && echo "::error::flutter drive did not finish in 25 minutes"
adb logcat -d > "$OUT/logcat.txt" 2>/dev/null || true
ls -la "$OUT"
exit "$rc"
