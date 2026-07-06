#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

ENV_FILE="${ORCHID_ANDROID_ENV_FILE:-$ORCHID_DIR/.secrets/android.env}"
PIN="${ANDROID_DEV_PIN:-}"

usage() {
  cat <<USAGE
Usage: $0 [--require-pin]

Wake and unlock Orchid through ADB using ANDROID_DEV_PIN from the environment
or from the uncommitted secret file:

  $ENV_FILE

Options:
  --require-pin  fail if the PIN is missing, even when the phone already looks unlocked
USAGE
}

load_secret() {
  if [[ -z "$PIN" && ! -f "$ENV_FILE" && -x "$ORCHID_SCRIPT_DIR/render-secrets.sh" ]]; then
    "$ORCHID_SCRIPT_DIR/render-secrets.sh" >/dev/null
  fi
  if [[ -z "$PIN" && -f "$ENV_FILE" ]]; then
    set -a
    # shellcheck disable=SC1090
    source "$ENV_FILE"
    set +a
    PIN="${ANDROID_DEV_PIN:-}"
  fi
}

require_pin=0
case "${1:-}" in
  --require-pin)
    require_pin=1
    ;;
  -h|--help|help)
    usage
    exit 0
    ;;
  '')
    ;;
  *)
    echo "Unknown argument: $1" >&2
    usage >&2
    exit 2
    ;;
esac

orchid_adb_connect
load_secret

if [[ "$require_pin" == 1 && -z "$PIN" ]]; then
  echo "ANDROID_DEV_PIN is not set. Run 'just orchid-secrets-render', add it to $ENV_FILE, or export it." >&2
  exit 2
fi

send_pin_as_keyevents() {
  local i digit keycode
  for ((i = 0; i < ${#PIN}; i++)); do
    digit="${PIN:i:1}"
    case "$digit" in
      [0-9]) keycode=$((7 + digit)) ;;
      *) echo "ANDROID_DEV_PIN contains a non-digit character; cannot use keyevent fallback." >&2; return 1 ;;
    esac
    orchid_adb_shell input keyevent "$keycode" >/dev/null 2>&1 || true
    sleep 0.08
  done
  orchid_adb_shell input keyevent KEYCODE_ENTER >/dev/null 2>&1 || true
}

attempt_unlock() {
  local method="$1"
  orchid_adb_shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
  sleep 0.5
  orchid_adb_shell input keyevent KEYCODE_MENU >/dev/null 2>&1 || true
  sleep 0.2
  orchid_adb_shell input swipe 540 1900 540 600 450 >/dev/null 2>&1 || true
  sleep 0.5
  case "$method" in
    text)
      orchid_adb_shell input text "$PIN" >/dev/null 2>&1 || true
      orchid_adb_shell input keyevent KEYCODE_ENTER >/dev/null 2>&1 || true
      ;;
    keyevent)
      send_pin_as_keyevents
      ;;
  esac
  sleep 1.2
}

orchid_adb_shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
sleep 0.4

if ! orchid_adb_is_locked; then
  echo "Orchid already appears unlocked."
  exit 0
fi

if [[ -z "$PIN" ]]; then
  echo "Orchid is locked and ANDROID_DEV_PIN is missing. Run 'just orchid-secrets-render', add it to $ENV_FILE, or export it." >&2
  exit 2
fi

# Same proven sequence from the MimiFit Flutter migration project, plus a
# numeric keyevent fallback for PIN keypads that do not accept `input text`.
attempt_unlock text
if orchid_adb_is_locked; then
  attempt_unlock keyevent
fi

if orchid_adb_is_locked; then
  echo "Unlock command was sent, but Orchid still appears locked." >&2
  exit 1
fi

echo "Orchid unlocked through ADB."
