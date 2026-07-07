#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

STATE_DIR="${ORCHID_UI_SESSION_STATE_DIR:-$ORCHID_DIR/.work/ui-session}"
PREV_STAY_ON_FILE="$STATE_DIR/previous-stay-on"

usage() {
  cat <<USAGE
Usage: $0 <on|off|status>

Manage Orchid's temporary ADB UI session mode.

Modes:
  on      Enable Android stay-awake-while-charging, then unlock Orchid.
  off     Disable Android stay-awake-while-charging.
  status  Show ADB reachability and the current stay-awake setting.

This is intended for short agent UI sessions, e.g. navigating apps and taking
screenshots. Always run `off` when done.
USAGE
}

raw_stay_on() {
  orchid_adb_shell settings get global stay_on_while_plugged_in 2>/dev/null | tr -d '\r' || true
}

explain_stay_on() {
  local value="$1"
  case "$value" in
    ''|null|0) echo "off" ;;
    1) echo "on while AC charging" ;;
    2) echo "on while USB charging" ;;
    3) echo "on while AC or USB charging" ;;
    4) echo "on while wireless charging" ;;
    7) echo "on while charging (AC, USB, or wireless)" ;;
    8) echo "on while docked" ;;
    15) echo "on while charging or docked (AC, USB, wireless, or dock)" ;;
    *) echo "custom bitmask: $value" ;;
  esac
}

set_stay_on_raw() {
  local value="$1"
  if [[ -z "$value" || "$value" == "null" ]]; then
    value=0
  fi
  if [[ "$value" == 0 ]]; then
    orchid_adb_shell svc power stayon false
  else
    orchid_adb_shell settings put global stay_on_while_plugged_in "$value"
  fi
}

show_status() {
  orchid_adb_connect
  orchid_adb_shell echo ok | grep -qx ok
  local value
  value="$(raw_stay_on)"
  echo "ADB: OK on $ORCHID_ADB_TARGET"
  echo "stay_on_while_plugged_in: ${value:-unknown} ($(explain_stay_on "${value:-}"))"
  if [[ -f "$PREV_STAY_ON_FILE" ]]; then
    local previous
    previous="$(cat "$PREV_STAY_ON_FILE")"
    echo "ui-session previous state: ${previous:-0} ($(explain_stay_on "${previous:-0}"))"
  else
    echo "ui-session previous state: none recorded"
  fi
  if orchid_adb_is_locked; then
    echo "screen/keyguard: locked or input-restricted"
  else
    echo "screen/keyguard: unlocked"
  fi
}

mode="${1:-}"
case "$mode" in
  on)
    orchid_adb_connect
    orchid_adb_shell echo ok | grep -qx ok
    mkdir -p "$STATE_DIR"
    previous="$(raw_stay_on)"
    printf '%s\n' "${previous:-0}" > "$PREV_STAY_ON_FILE"
    orchid_adb_shell svc power stayon true
    if ! "$ORCHID_SCRIPT_DIR/unlock.sh"; then
      echo "Unlock failed; restoring previous stay-awake state." >&2
      set_stay_on_raw "${previous:-0}" || true
      exit 1
    fi
    echo "Orchid UI session is ON."
    echo "Reminder: run 'just orchid-ui-session-off' when done."
    show_status
    ;;
  off)
    orchid_adb_connect
    if [[ -f "$PREV_STAY_ON_FILE" ]]; then
      previous="$(cat "$PREV_STAY_ON_FILE")"
      set_stay_on_raw "${previous:-0}"
      rm -f "$PREV_STAY_ON_FILE"
      echo "Orchid UI session is OFF; restored previous stay-awake state."
    else
      orchid_adb_shell svc power stayon false
      echo "Orchid UI session is OFF; no previous state was recorded, forced off."
    fi
    show_status
    ;;
  status)
    show_status
    ;;
  -h|--help|help|'')
    usage
    ;;
  *)
    echo "Unknown mode: $mode" >&2
    usage >&2
    exit 2
    ;;
esac
