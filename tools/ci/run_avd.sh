#!/usr/bin/env bash
# For disposable GitHub-hosted Linux runners only.
set -euo pipefail
: "${ANDROID_HOME:?}" "${API:?}" "${DISPLAY_SPEC:?}"
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/emulator:$ANDROID_HOME/platform-tools:$PATH"
export ANDROID_SERIAL=emulator-5554
image="system-images;android-$API;google_apis;x86_64"
sudo chown "$(id -un)" /dev/kvm
sdkmanager --install 'emulator' "$image"
avdmanager create avd --force --name vigil --package "$image" --device pixel <<< no
adb start-server
emulator @vigil -port 5554 -no-window -no-audio -no-boot-anim -no-snapshot -gpu swiftshader_indirect -accel on -camera-back none -camera-front none > emulator.log 2>&1 &
pid=$!
cleanup() {
  if [[ $? != 0 ]]; then
    tail -50 emulator.log || true
    timeout 10 adb exec-out screencap -p > failure.png || true
    timeout 10 adb logcat -d -t 600 > logcat.txt || true
  fi
  kill "$pid" 2>/dev/null || true
}
trap cleanup EXIT
timeout 240 adb wait-for-device
timeout 240 bash -c 'until adb shell getprop sys.boot_completed | grep -q 1; do sleep 3; done'
adb shell input keyevent 82
adb shell wm size "${DISPLAY_SPEC%:*}"
adb shell wm density "${DISPLAY_SPEC#*:}"
adb shell wm size
adb shell wm density
adb install -t app-debug.apk
python3 tools/ci/android_smoke.py
