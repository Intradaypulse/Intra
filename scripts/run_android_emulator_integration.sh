#!/usr/bin/env bash
# Run from the repository root. Keep the original integration tests intact.
set -euo pipefail
serial="${ANDROID_SERIAL:-emulator-5554}"
root="$(pwd)"
logs="$root/device-logs"
mkdir -p "$logs"
flutter_pid=""
collect_diagnostics() {
  status=$?
  trap - EXIT
  set +e
  if [[ -n "$flutter_pid" ]] && kill -0 "$flutter_pid" 2>/dev/null; then
    kill -TERM "$flutter_pid" 2>/dev/null
    wait "$flutter_pid" 2>/dev/null
  fi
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

# Only the disposable CI emulator gets the permissions needed by these
# consented integration fixtures. Never grant permissions on a physical phone.
package=com.pdfmateapp.pdfmate
if [[ "$serial" != emulator-* ]] ||
   [[ "$(timeout 8s adb -s "$serial" shell getprop ro.kernel.qemu | tr -d '\r')" != 1 &&
      "$(timeout 8s adb -s "$serial" shell getprop ro.boot.qemu | tr -d '\r')" != 1 ]]; then
  echo "Refusing automatic permission setup on a non-emulator." | tee "$logs/permissions.txt"
  exit 75
fi
sdk="$(timeout 8s adb -s "$serial" shell getprop ro.build.version.sdk | tr -d '\r')"
if [[ ! "$sdk" =~ ^[0-9]+$ ]]; then
  echo "Unable to determine Android API level." | tee "$logs/permissions.txt"
  exit 75
fi

grant_test_permissions() {
  local permission package_dump
  local grant_deadline=$((SECONDS + 240))
  local -a permissions=(android.permission.CAMERA)
  if (( sdk <= 28 )); then
    permissions+=(android.permission.READ_EXTERNAL_STORAGE android.permission.WRITE_EXTERNAL_STORAGE)
  fi
  # Flutter installs exactly once. Wait for that install to register the
  # package; granting before camera/storage tests avoids unattended OS dialogs.
  while ! timeout 8s adb -s "$serial" shell pm path "$package" 2>/dev/null | grep -q '^package:'; do
    if (( SECONDS >= grant_deadline )) || ! kill -0 "$flutter_pid" 2>/dev/null; then
      echo "Test package did not become available; permission setup failed."
      return 75
    fi
    sleep 2
  done
  for permission in "${permissions[@]}"; do
    timeout 15s adb -s "$serial" shell pm grant "$package" "$permission" || return 75
  done
  package_dump="$(timeout 15s adb -s "$serial" shell dumpsys package "$package")" || return 75
  for permission in "${permissions[@]}"; do
    if ! grep -Fq "$permission: granted=true" <<< "$package_dump"; then
      echo "Expected permission not granted: $permission"
      return 75
    fi
    echo "Granted test permission on API $sdk: $permission"
  done
}

# Avoid the redundant explicit APK installation that previously hung on API 24.
timeout 20s adb -s "$serial" logcat -c || true
cd "$root/buildapp"
timeout --kill-after=30s 25m flutter test integration_test/app_smoke_test.dart \
  -d "$serial" --reporter expanded > "$logs/flutter-test.log" 2>&1 &
flutter_pid=$!

if ! grant_test_permissions > "$logs/permissions.txt" 2>&1; then
  cat "$logs/permissions.txt"
  if kill -0 "$flutter_pid" 2>/dev/null; then
    kill -TERM "$flutter_pid" 2>/dev/null || true
  fi
  wait "$flutter_pid" 2>/dev/null || true
  flutter_pid=""
  cat "$logs/flutter-test.log"
  exit 75
fi
cat "$logs/permissions.txt"

status=0
wait "$flutter_pid" || status=$?
flutter_pid=""
cat "$logs/flutter-test.log"
exit "$status"
