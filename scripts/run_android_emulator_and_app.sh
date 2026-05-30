#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

START_FLUTTER_DEBUG=0
if [[ "${1:-}" == "--flutter" ]]; then
  START_FLUTTER_DEBUG=1
fi

find_emulator_bin() {
  if command -v emulator >/dev/null 2>&1; then
    command -v emulator
    return
  fi

  local candidates=(
    "$HOME/Library/Android/sdk/emulator/emulator"
    "/opt/homebrew/share/android-commandlinetools/emulator/emulator"
    "${ANDROID_SDK_ROOT:-}/emulator/emulator"
    "${ANDROID_HOME:-}/emulator/emulator"
  )

  for c in "${candidates[@]}"; do
    if [[ -n "$c" && -x "$c" ]]; then
      echo "$c"
      return
    fi
  done

  return 1
}

ensure_adb() {
  if command -v adb >/dev/null 2>&1; then
    return
  fi
  echo "adb not found in PATH. Install Android platform-tools and ensure adb is available." >&2
  exit 1
}

ensure_emulator_running() {
  ensure_adb

  if adb devices | awk 'NR>1 && $2=="device" && $1 ~ /^emulator-/' | grep -q .; then
    echo "An emulator is already running."
    return
  fi

  local emulator_bin
  if ! emulator_bin="$(find_emulator_bin)"; then
    echo "Android emulator binary not found." >&2
    echo "Install Android Emulator via SDK Manager and/or add it to PATH." >&2
    exit 1
  fi

  local avd
  avd="$($emulator_bin -list-avds | head -n 1 || true)"
  if [[ -z "$avd" ]]; then
    echo "No Android Virtual Device found." >&2
    echo "Create one in Android Studio Device Manager first." >&2
    exit 1
  fi

  echo "Starting emulator: $avd"
  nohup "$emulator_bin" -avd "$avd" >/tmp/idlefantasy-emulator.log 2>&1 &

  adb wait-for-device
  local tries=0
  until adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r' | grep -q '^1$'; do
    tries=$((tries + 1))
    if [[ $tries -gt 180 ]]; then
      echo "Emulator boot timeout. Check /tmp/idlefantasy-emulator.log" >&2
      exit 1
    fi
    sleep 2
  done

  echo "Emulator is ready."
}

build_and_install() {
  local java_home
  java_home="$(/usr/libexec/java_home -v 21)"

  # Clear stale staged APK payloads from previous failed installs.
  adb shell rm -f /data/local/tmp/app-debug.apk /data/local/tmp/*.idsig /data/local/tmp/*.dm >/dev/null 2>&1 || true

  local install_log
  install_log="$(mktemp)"
  if ! JAVA_HOME="$java_home" ./gradlew :app:installDebug | tee "$install_log"; then
    if grep -q "INSTALL_FAILED_INSUFFICIENT_STORAGE" "$install_log"; then
      echo "Install failed: emulator storage is full." >&2
    else
      echo "Install failed." >&2
    fi
    echo "Quick fixes:" >&2
    echo "  1) Open Android Studio Device Manager and Wipe Data on this AVD." >&2
    echo "  2) Or create a new AVD with larger internal storage." >&2
    rm -f "$install_log"
    exit 1
  fi
  rm -f "$install_log"
}

launch_app() {
  ensure_adb
  local app_id="com.tristinbaker.idlefantasy"
  adb shell am start -n "$app_id/com.fantasyidler.MainActivity" >/dev/null
  echo "Launched $app_id"

  if [[ $START_FLUTTER_DEBUG -eq 1 ]]; then
    adb shell am start -W -a android.intent.action.MAIN -n "$app_id/com.fantasyidler.FlutterDebugActivity" >/dev/null
    echo "Launched FlutterDebugActivity"
  fi
}

ensure_emulator_running
build_and_install
launch_app

echo "Done. For Flutter, run:"
DEVICE_ID="$(adb devices | awk 'NR>1 && $2=="device" && $1 ~ /^emulator-/ {print $1; exit}')"
if [[ -z "$DEVICE_ID" ]]; then
  DEVICE_ID="<emulator-id>"
fi
echo "  cd /Users/alex/Documents/FlutterModules/idle_fantasy_flutter"
echo "  flutter attach -d $DEVICE_ID"
if [[ $START_FLUTTER_DEBUG -eq 0 ]]; then
  echo "If attach waits, rerun with:"
  echo "  bash scripts/run_android_emulator_and_app.sh --flutter"
fi
