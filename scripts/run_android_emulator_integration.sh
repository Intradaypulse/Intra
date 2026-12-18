#!/usr/bin/env bash
# Run from the repository root. Keep the original integration tests intact.
set -euo pipefail
serial="${ANDROID_SERIAL:-emulator-5554}"
root="$(pwd)"
logs="$root/device-logs"
mkdir -p "$logs"
collect_diagnostics() {
  status=$?
  trap - EXIT
  set +e
  timeout 30s adb -s "$serial" get-state > "$logs/adb-state.txt" 2>&1
  timeout 30s adb -s "$serial" logcat -d -v threadtime > "$logs/logcat.txt" 2>&1
  timeout 30s adb -s "$serial" shell dumpsys activity activities > "$logs/activities.txt" 2>&1
  echo "$status" > "$logs/exit-code.txt"
  exit "$status"
}
trap collect_diagnostics EXIT

# Boot complete alone does not guarantee a responsive package manager.
# Bound every ADB request; do not turn a device failure into an app pass.
ready=false
deadline=$((SECONDS + 120))
while (( SECONDS < deadline )); do
  if [[ "$(timeout 8s adb -s "$serial" get-state 2>/dev/null | tr -d '\r' || true)" == device ]] &&
     [[ "$(timeout 8s adb -s "$serial" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r' || true)" == 1 ]] &&
     timeout 8s adb -s "$serial" shell pm path android 2>/dev/null | grep -q '^package:'; then
    ready=true
    break
  fi
  sleep 2
done
if [[ "$ready" != true ]]; then
  echo "ADB/package manager not ready; integration tests not run." | tee "$logs/flutter-test.log"
  exit 75
fi

# Flutter's integration runner builds/installs its own APK. Do not manually
# install the prebuilt APK first: API 24 previously hung on the second install.
timeout 20s adb -s "$serial" logcat -c || true
cd "$root/buildapp"
timeout --kill-after=30s 25m flutter test integration_test/app_smoke_test.dart \
  -d "$serial" --reporter expanded 2>&1 | tee "$logs/flutter-test.log"
