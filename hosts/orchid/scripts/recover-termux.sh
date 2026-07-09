#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

TERMUX_PACKAGE="com.termux"
TERMUX_RUN_COMMAND_SERVICE="com.termux/.app.RunCommandService"
RECOVERY_COMMAND="${ORCHID_TERMUX_RECOVERY_COMMAND:-sshd;tmux new -Ad -s $ORCHID_TMUX_SESSION}"

usage() {
  cat <<USAGE
Usage: $0 [status|auto|run-command|ui]

Recover Orchid's Termux SSH/tmux channel using the durable ADB/Tailscale
control plane.

Modes:
  status       Show current ADB/Termux/SSH/tmux layers
  auto         Try Termux RUN_COMMAND first, then UI typing fallback (default)
  run-command Try Termux RUN_COMMAND only; usually blocked for adb shell
  ui          Open Termux and type the recovery command; requires unlocked screen

Environment:
  ORCHID_ADB_TARGET              default: $ORCHID_ADB_TARGET
  ORCHID_TERMUX_RECOVERY_COMMAND default: $RECOVERY_COMMAND
USAGE
}

status() {
  echo "== ADB =="
  orchid_adb_connect
  orchid_adb_shell echo ok

  echo
  echo "== Termux processes =="
  orchid_adb_shell "ps -A | grep -E 'com.termux|sshd|tmux' | grep -v grep" || true

  echo
  echo "== SSH port =="
  orchid_tcp_check "$ORCHID_SSH_HOST" "$ORCHID_SSH_PORT" 3 || orchid_tcp_check "$ORCHID_SSH_FALLBACK_HOST" "$ORCHID_SSH_PORT" 3 || true

  echo
  echo "== SSH tmux =="
  orchid_ssh_base 'tmux ls' || true

  echo
  echo "== Lock state =="
  if orchid_adb_is_locked; then
    echo "LOCKED: UI recovery needs the phone unlocked."
  else
    echo "UNLOCKED: UI recovery can type into Termux."
  fi
}

try_run_command() {
  local out rc=0 escaped_command
  echo "== Trying Termux RUN_COMMAND service =="
  escaped_command="${RECOVERY_COMMAND//\'/\'\\\'\'}"
  set +e
  out="$(orchid_adb shell "am startservice \
    -n '$TERMUX_RUN_COMMAND_SERVICE' \
    -a com.termux.RUN_COMMAND \
    --es com.termux.RUN_COMMAND_PATH /data/data/com.termux/files/usr/bin/bash \
    --esa com.termux.RUN_COMMAND_ARGUMENTS '-lc,$escaped_command' \
    --ez com.termux.RUN_COMMAND_BACKGROUND true" 2>&1)"
  rc=$?
  set -e
  echo "$out"
  if [[ "$rc" == 0 && "$out" != *"Requires permission"* && "$out" != *"Error:"* ]]; then
    sleep 3
    return 0
  fi
  return 1
}

input_text_escape() {
  # Android's `input text` uses %s for spaces. Pass it through a quoted remote
  # shell command so hyphens and percent signs are not reinterpreted.
  local text="$1"
  text="${text// /%s}"
  printf '%s\n' "$text"
}

clear_termux_line() {
  orchid_adb_shell input keyevent MOVE_END || true
  for _ in {1..80}; do
    orchid_adb_shell input keyevent DEL >/dev/null 2>&1 || true
  done
}

input_termux_line() {
  local line escaped
  line="$1"
  escaped="$(input_text_escape "$line")"
  clear_termux_line
  orchid_adb shell "input text '$escaped'"
  orchid_adb_shell input keyevent ENTER
  sleep 0.8
}

try_ui() {
  echo "== Trying UI typing fallback =="
  orchid_adb_shell input keyevent WAKEUP || true
  sleep 1
  if orchid_adb_is_locked; then
    echo "Phone is locked; trying Orchid ADB PIN unlock helper..."
    if ! "$ORCHID_SCRIPT_DIR/unlock.sh"; then
      cat >&2 <<EOF
Phone is locked and automatic unlock failed. Unlock Orchid manually, keep Termux visible or reachable, then rerun:

  just orchid-termux-recover-ui

ADB is still working, but Android prevents UI typing through the keyguard.
EOF
      return 1
    fi
  fi

  orchid_adb_shell monkey -p "$TERMUX_PACKAGE" 1 >/dev/null 2>&1 || true
  sleep 2
  clear_termux_line
  input_termux_line "/data/data/com.termux/files/usr/bin/sshd"
  input_termux_line "/data/data/com.termux/files/usr/bin/tmux new -Ad -s $ORCHID_TMUX_SESSION"
  sleep 4
}

verify_recovered() {
  echo "== Verifying recovery =="
  local ok=0
  if orchid_tcp_check "$ORCHID_SSH_HOST" "$ORCHID_SSH_PORT" 5 || orchid_tcp_check "$ORCHID_SSH_FALLBACK_HOST" "$ORCHID_SSH_PORT" 5; then
    ok=1
  fi
  if [[ "$ok" == 1 ]]; then
    orchid_ssh_base 'set -e; echo "whoami=$(whoami)"; tmux ls'
    return 0
  fi
  return 1
}

mode="${1:-auto}"
case "$mode" in
  help|-h|--help)
    usage
    ;;
  status)
    status
    ;;
  run-command)
    orchid_adb_connect
    try_run_command
    verify_recovered
    ;;
  ui)
    orchid_adb_connect
    try_ui
    verify_recovered
    ;;
  auto)
    orchid_adb_connect
    if try_run_command; then
      verify_recovered && exit 0
      echo "RUN_COMMAND returned but SSH is still down; trying UI fallback..."
    else
      echo "RUN_COMMAND is unavailable; trying UI fallback..."
    fi
    try_ui
    verify_recovered
    ;;
  *)
    echo "Unknown mode: $mode" >&2
    usage >&2
    exit 2
    ;;
esac
