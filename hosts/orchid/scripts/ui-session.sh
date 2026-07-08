#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

STATE_DIR="${ORCHID_UI_SESSION_STATE_DIR:-$ORCHID_DIR/.work/ui-session}"
PREV_STAY_ON_FILE="$STATE_DIR/previous-stay-on"
PREV_SCREEN_OFF_TIMEOUT_FILE="$STATE_DIR/previous-screen-off-timeout"
KEEPALIVE_PID_FILE="$STATE_DIR/keepalive.pid"
KEEPALIVE_LOG_FILE="$STATE_DIR/keepalive.log"
UI_SESSION_SCREEN_OFF_TIMEOUT_MS="${ORCHID_UI_SESSION_SCREEN_OFF_TIMEOUT_MS:-1800000}"
UI_SESSION_KEEPALIVE_INTERVAL_SECONDS="${ORCHID_UI_SESSION_KEEPALIVE_INTERVAL_SECONDS:-20}"

usage() {
  cat <<USAGE
Usage: $0 <on|off|status>

Manage Orchid's temporary ADB UI session mode.

Modes:
  on      Enable long-running UI guardrails, then unlock Orchid.
  off     Restore Android UI/power settings recorded by 'on'.
  status  Show ADB reachability and current/recorded UI guardrail state.

This is intended for bounded agent UI sessions, e.g. navigating apps and taking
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

raw_screen_off_timeout() {
  orchid_adb_shell settings get system screen_off_timeout 2>/dev/null | tr -d '\r' || true
}

explain_screen_off_timeout() {
  local value="$1"
  if [[ -z "$value" || "$value" == "null" ]]; then
    echo "unknown"
    return
  fi
  if [[ "$value" =~ ^[0-9]+$ ]]; then
    if (( value >= 60000 )); then
      echo "$((value / 60000)) min"
    else
      echo "$((value / 1000)) sec"
    fi
  else
    echo "custom: $value"
  fi
}

set_screen_off_timeout_raw() {
  local value="$1"
  if [[ -n "$value" && "$value" != "null" ]]; then
    orchid_adb_shell settings put system screen_off_timeout "$value"
  fi
}

restore_recorded_state() {
  local previous_stay_on="${1:-}"
  local previous_screen_off_timeout="${2:-}"
  set_stay_on_raw "${previous_stay_on:-0}" || true
  set_screen_off_timeout_raw "$previous_screen_off_timeout" || true
}

cleanup_recorded_state() {
  rm -f "$PREV_STAY_ON_FILE" "$PREV_SCREEN_OFF_TIMEOUT_FILE"
}

restore_after_on_failure() {
  local previous_stay_on="${1:-}"
  local previous_screen_off_timeout="${2:-}"
  local had_existing_state="${3:-0}"
  if [[ "$had_existing_state" == 1 ]]; then
    return 0
  fi
  restore_recorded_state "$previous_stay_on" "$previous_screen_off_timeout"
  stop_keepalive
  cleanup_recorded_state
}

keepalive_pid_is_running() {
  [[ -f "$KEEPALIVE_PID_FILE" ]] || return 1
  local pid
  pid="$(cat "$KEEPALIVE_PID_FILE")"
  [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null
}

start_keepalive() {
  mkdir -p "$STATE_DIR"
  if keepalive_pid_is_running; then
    return 0
  fi
  rm -f "$KEEPALIVE_PID_FILE"
  : > "$KEEPALIVE_LOG_FILE"
  nohup bash "$ORCHID_SCRIPT_DIR/ui-session.sh" keepalive >>"$KEEPALIVE_LOG_FILE" 2>&1 &
  printf '%s\n' "$!" > "$KEEPALIVE_PID_FILE"
}

stop_keepalive() {
  if keepalive_pid_is_running; then
    local pid
    pid="$(cat "$KEEPALIVE_PID_FILE")"
    kill "$pid" 2>/dev/null || true
  fi
  rm -f "$KEEPALIVE_PID_FILE"
}

run_keepalive() {
  while [[ -f "$PREV_STAY_ON_FILE" || -f "$PREV_SCREEN_OFF_TIMEOUT_FILE" ]]; do
    date '+%Y-%m-%dT%H:%M:%S%z keepalive tick'
    orchid_adb_connect || true
    orchid_adb_shell input keyevent WAKEUP >/dev/null 2>&1 || true
    if orchid_adb_is_locked; then
      "$ORCHID_SCRIPT_DIR/unlock.sh" || true
    fi
    sleep "$UI_SESSION_KEEPALIVE_INTERVAL_SECONDS"
  done
}

show_status() {
  orchid_adb_connect
  orchid_adb_shell echo ok | grep -qx ok
  local value screen_timeout
  value="$(raw_stay_on)"
  screen_timeout="$(raw_screen_off_timeout)"
  echo "ADB: OK on $ORCHID_ADB_TARGET"
  echo "stay_on_while_plugged_in: ${value:-unknown} ($(explain_stay_on "${value:-}"))"
  if [[ -f "$PREV_STAY_ON_FILE" ]]; then
    local previous
    previous="$(cat "$PREV_STAY_ON_FILE")"
    echo "ui-session previous stay-on: ${previous:-0} ($(explain_stay_on "${previous:-0}"))"
  else
    echo "ui-session previous stay-on: none recorded"
  fi
  echo "screen_off_timeout: ${screen_timeout:-unknown} ($(explain_screen_off_timeout "${screen_timeout:-}"))"
  if [[ -f "$PREV_SCREEN_OFF_TIMEOUT_FILE" ]]; then
    local previous_timeout
    previous_timeout="$(cat "$PREV_SCREEN_OFF_TIMEOUT_FILE")"
    echo "ui-session previous screen timeout: ${previous_timeout:-unknown} ($(explain_screen_off_timeout "${previous_timeout:-}"))"
  else
    echo "ui-session previous screen timeout: none recorded"
  fi
  if keepalive_pid_is_running; then
    echo "ui-session keepalive: running (pid $(cat "$KEEPALIVE_PID_FILE"), every ${UI_SESSION_KEEPALIVE_INTERVAL_SECONDS}s)"
  else
    echo "ui-session keepalive: not running"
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
    had_existing_state=0
    if [[ -f "$PREV_STAY_ON_FILE" || -f "$PREV_SCREEN_OFF_TIMEOUT_FILE" ]]; then
      had_existing_state=1
    fi
    if [[ -f "$PREV_STAY_ON_FILE" ]]; then
      previous="$(cat "$PREV_STAY_ON_FILE")"
    else
      previous="$(raw_stay_on)"
      printf '%s\n' "${previous:-0}" > "$PREV_STAY_ON_FILE"
    fi
    if [[ -f "$PREV_SCREEN_OFF_TIMEOUT_FILE" ]]; then
      previous_timeout="$(cat "$PREV_SCREEN_OFF_TIMEOUT_FILE")"
    else
      previous_timeout="$(raw_screen_off_timeout)"
      printf '%s\n' "${previous_timeout:-}" > "$PREV_SCREEN_OFF_TIMEOUT_FILE"
    fi
    if ! orchid_adb_shell svc power stayon true; then
      echo "Failed to enable stay-awake mode; restoring previous UI session state." >&2
      restore_after_on_failure "${previous:-0}" "${previous_timeout:-}" "$had_existing_state"
      exit 1
    fi
    if ! set_screen_off_timeout_raw "$UI_SESSION_SCREEN_OFF_TIMEOUT_MS"; then
      echo "Failed to extend screen timeout; restoring previous UI session state." >&2
      restore_after_on_failure "${previous:-0}" "${previous_timeout:-}" "$had_existing_state"
      exit 1
    fi
    if ! "$ORCHID_SCRIPT_DIR/unlock.sh"; then
      echo "Unlock failed; restoring previous UI session state." >&2
      restore_after_on_failure "${previous:-0}" "${previous_timeout:-}" "$had_existing_state"
      exit 1
    fi
    start_keepalive
    echo "Orchid UI session is ON."
    echo "Reminder: run 'just orchid-ui-session-off' when done."
    show_status
    ;;
  off)
    orchid_adb_connect
    stop_keepalive
    if [[ -f "$PREV_STAY_ON_FILE" || -f "$PREV_SCREEN_OFF_TIMEOUT_FILE" ]]; then
      previous="0"
      previous_timeout=""
      [[ -f "$PREV_STAY_ON_FILE" ]] && previous="$(cat "$PREV_STAY_ON_FILE")"
      [[ -f "$PREV_SCREEN_OFF_TIMEOUT_FILE" ]] && previous_timeout="$(cat "$PREV_SCREEN_OFF_TIMEOUT_FILE")"
      restore_recorded_state "${previous:-0}" "${previous_timeout:-}"
      cleanup_recorded_state
      echo "Orchid UI session is OFF; restored previous UI session state."
    else
      orchid_adb_shell svc power stayon false
      echo "Orchid UI session is OFF; no previous state was recorded, forced stay-awake off."
    fi
    show_status
    ;;
  status)
    show_status
    ;;
  keepalive)
    run_keepalive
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
