#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

PACKAGE="$(orchid_fact adb_auto_enable.package)"
PATCHED_COMMIT="$(orchid_fact adb_auto_enable.patched_commit)"
BUILD_TYPE="${ORCHID_ADB_AUTO_ENABLE_BUILD_TYPE:-debug}"
APK_DIR="${ORCHID_ADB_AUTO_ENABLE_APK_DIR:-$ORCHID_DIR/.work/apks}"
APK_PATH="${ORCHID_ADB_AUTO_ENABLE_APK_PATH:-$APK_DIR/${PACKAGE}-orchid-${PATCHED_COMMIT:0:12}-${BUILD_TYPE}.apk}"
ADB_TARGET="$ORCHID_ADB_TARGET"
ADB_SERIAL="${ORCHID_ADB_SERIAL:-$ADB_TARGET}"
WEB_URL="$ORCHID_ADB_WEB_URL"
WEB_FALLBACK_URL="$ORCHID_ADB_WEB_FALLBACK_URL"

usage() {
  cat <<USAGE
Usage: $0 [--build] [--serial SERIAL]

Install the reproducibly built Orchid adb-auto-enable APK without wiping app
data. By default this targets Orchid over Tailscale at $ADB_TARGET. For first
bootstrap or recovery, pass --serial <usb-serial> or set ORCHID_ADB_SERIAL.

Environment overrides:
  ORCHID_ADB_AUTO_ENABLE_APK_PATH
  ORCHID_ADB_AUTO_ENABLE_BUILD_TYPE
  ORCHID_ADB_SERIAL
  ORCHID_ADB_TARGET
USAGE
}

require_adb() {
  command -v adb >/dev/null 2>&1 || {
    echo "adb is required. Install android-platform-tools first." >&2
    exit 1
  }
}

adb_serial() {
  adb -s "$ADB_SERIAL" "$@"
}

build_first=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --build)
      build_first=1
      shift
      ;;
    --serial)
      [[ $# -ge 2 ]] || {
        echo "--serial requires a value" >&2
        exit 2
      }
      ADB_SERIAL="$2"
      shift 2
      ;;
    -h|--help|help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

require_adb
if [[ "$build_first" == 1 || ! -f "$APK_PATH" ]]; then
  "$ORCHID_SCRIPT_DIR/adb-auto-enable-build.sh"
fi
[[ -f "$APK_PATH" ]] || { echo "APK not found: $APK_PATH" >&2; exit 1; }

if [[ "$ADB_SERIAL" == "$ADB_TARGET" ]]; then
  orchid_adb_connect
  ADB_TARGET="$ORCHID_ADB_TARGET"
  ADB_SERIAL="$ADB_TARGET"
fi

# install -r preserves app data, including the generated ADB key and pairing state.
adb_serial install -r "$APK_PATH"
adb_serial shell pm grant "$PACKAGE" android.permission.WRITE_SECURE_SETTINGS || true
adb_serial shell am start -n "$PACKAGE/.MainActivity" >/dev/null || true

if command -v curl >/dev/null 2>&1; then
  for _ in {1..10}; do
    if curl -fsS --max-time 2 "$WEB_URL/api/status" >/dev/null 2>&1 || \
      curl -fsS --max-time 2 "$WEB_FALLBACK_URL/api/status" >/dev/null 2>&1; then
      break
    fi
    sleep 1
  done
fi

echo "Installed $APK_PATH on $ADB_SERIAL"
echo "Important: do not uninstall or clear app data unless you are ready to pair again."
