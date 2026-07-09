#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

VERSION="${ADB_AUTO_ENABLE_VERSION:-v0.2.6}"
APK_URL="${ADB_AUTO_ENABLE_APK_URL:-https://github.com/mouldybread/adb-auto-enable/releases/download/${VERSION}/app-release.apk}"
APK_SHA256="${ADB_AUTO_ENABLE_APK_SHA256:-92d8cb93d55b849dbb616920d98b8762a8adc6dd746215490b7614acd4284a32}"
APK_PATH="${ADB_AUTO_ENABLE_APK_PATH:-/tmp/orchid-adb-auto-enable-${VERSION}.apk}"
PACKAGE="com.tpn.adbautoenable"
ADB_TARGET="$ORCHID_ADB_TARGET"
ADB_SERIAL="${ORCHID_ADB_SERIAL:-}"
WEB_URL="$ORCHID_ADB_WEB_URL"
WEB_FALLBACK_URL="$ORCHID_ADB_WEB_FALLBACK_URL"

usage() {
  cat <<USAGE
Usage: $0 <command>

Commands:
  download   Download and verify the upstream release APK in /tmp
  install    Install the APK to the currently connected USB/Wireless ADB device
  grant      Grant WRITE_SECURE_SETTINGS via ADB
  status     Show package permission and service status
  api-status Show adb-auto-enable Web API status over Tailscale
  switch     Ask adb-auto-enable to switch local ADB to 5555
  pair PORT CODE
             Pair adb-auto-enable with Android Wireless Debugging
  logs       Show adb-auto-enable Web API logs
  connect    Connect to Orchid ADB on ${ADB_TARGET}
  smoke      Run input + screenshot smoke test through ${ADB_TARGET}
  rollback   Stop and uninstall the APK

Environment overrides:
  ADB_AUTO_ENABLE_VERSION, ADB_AUTO_ENABLE_APK_URL, ADB_AUTO_ENABLE_APK_SHA256,
  ADB_AUTO_ENABLE_APK_PATH, ORCHID_ADB_TARGET, ORCHID_ADB_SERIAL
USAGE
}

require_adb() {
  command -v adb >/dev/null 2>&1 || {
    echo "adb is required. Install android-platform-tools first." >&2
    exit 1
  }
}

adb_base() {
  if [[ -n "$ADB_SERIAL" ]]; then
    adb -s "$ADB_SERIAL" "$@"
  else
    adb "$@"
  fi
}

adb_target() {
  adb -s "$ADB_TARGET" "$@"
}

curl_web() {
  local path_or_url="$1"
  shift
  local primary fallback
  if [[ "$path_or_url" == http* ]]; then
    primary="$path_or_url"
    fallback="$path_or_url"
  else
    primary="$WEB_URL$path_or_url"
    fallback="$WEB_FALLBACK_URL$path_or_url"
  fi
  curl -fsS "$@" "$primary" || curl -fsS "$@" "$fallback"
}

download_apk() {
  if [[ ! -f "$APK_PATH" ]]; then
    curl -fL "$APK_URL" -o "$APK_PATH"
  fi
  local actual
  actual="$(shasum -a 256 "$APK_PATH" | awk '{print $1}')"
  if [[ "$actual" != "$APK_SHA256" ]]; then
    echo "SHA256 mismatch for $APK_PATH" >&2
    echo "expected: $APK_SHA256" >&2
    echo "actual:   $actual" >&2
    exit 1
  fi
  echo "$APK_PATH"
}

case "${1:-}" in
  download)
    download_apk
    ;;
  install)
    require_adb
    apk="$(download_apk)"
    adb_base install -r "$apk"
    ;;
  grant)
    require_adb
    adb_base shell pm grant "$PACKAGE" android.permission.WRITE_SECURE_SETTINGS
    ;;
  status)
    require_adb
    adb_base shell dumpsys package "$PACKAGE" | grep -E 'versionName|WRITE_SECURE_SETTINGS|granted=' || true
    adb_base shell dumpsys activity services | grep -i 'AdbConfigService' || true
    ;;
  api-status)
    curl_web /api/status --max-time 10
    echo
    ;;
  switch)
    curl_web /api/switch --max-time 10 -X GET
    echo
    ;;
  pair)
    port="${2:-}"
    code="${3:-}"
    if [[ -z "$port" || -z "$code" ]]; then
      echo "Usage: $0 pair <pairing-port> <pairing-code>" >&2
      exit 2
    fi
    curl_web /api/pair --max-time 20 -X POST -d "port=$port&code=$code"
    echo
    ;;
  logs)
    curl_web /api/logs --max-time 20
    echo
    ;;
  connect)
    require_adb
    orchid_adb_connect
    ADB_TARGET="$ORCHID_ADB_TARGET"
    adb devices -l
    ;;
  smoke)
    require_adb
    orchid_adb_connect
    ADB_TARGET="$ORCHID_ADB_TARGET"
    adb_target shell input keyevent HOME
    adb_target shell screencap -p /sdcard/Download/orchid-adb-auto-test.png
    adb_target pull /sdcard/Download/orchid-adb-auto-test.png "$HOME/Downloads/orchid-adb-auto-test.png"
    echo "Wrote $HOME/Downloads/orchid-adb-auto-test.png"
    ;;
  rollback)
    require_adb
    adb disconnect "$ADB_TARGET" || true
    adb_base shell am force-stop "$PACKAGE" || true
    adb_base uninstall "$PACKAGE" || true
    ;;
  -h|--help|help|'')
    usage
    ;;
  *)
    echo "Unknown command: $1" >&2
    usage >&2
    exit 2
    ;;
esac
