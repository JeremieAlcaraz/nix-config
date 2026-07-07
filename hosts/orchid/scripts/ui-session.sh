#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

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

show_status() {
  orchid_adb_connect
  orchid_adb_shell echo ok | grep -qx ok
  local value
  value="$(raw_stay_on)"
  echo "ADB: OK on $ORCHID_ADB_TARGET"
  echo "stay_on_while_plugged_in: ${value:-unknown} ($(explain_stay_on "${value:-}"))"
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
    orchid_adb_shell svc power stayon true
    "$ORCHID_SCRIPT_DIR/unlock.sh"
    echo "Orchid UI session is ON."
    echo "Reminder: run 'just orchid-ui-session-off' when done."
    show_status
    ;;
  off)
    orchid_adb_connect
    orchid_adb_shell svc power stayon false
    echo "Orchid UI session is OFF."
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
