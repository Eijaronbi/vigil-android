#!/usr/bin/env bash
# For disposable GitHub-hosted Linux runners only.
set -euo pipefail
: "${DISPLAY_SPEC:?}"
# Emulator lifetime and readiness are managed by android-emulator-runner.
cleanup() {
  if [[ $? != 0 ]]; then
    timeout 10 adb exec-out screencap -p > failure.png || true
    timeout 10 adb logcat -d -t 600 > logcat.txt || true
  fi
}
trap cleanup EXIT
adb shell input keyevent 82
adb shell wm size "${DISPLAY_SPEC%:*}"
adb shell wm density "${DISPLAY_SPEC#*:}"
adb shell wm size
adb shell wm density
adb install -t app-debug.apk
python3 tools/ci/android_smoke.py 2>&1 | tee /tmp/vigil-smoke || {
  grep '^AssertionError: Vigil did not display' /tmp/vigil-smoke | tail -1 | sed 's/^/::error::/'
  exit 1
}
