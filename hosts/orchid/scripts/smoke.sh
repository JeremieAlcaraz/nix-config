#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

SIMULATE_TERMUX_FAILURE=0
SIMULATED_FAILURE_ACTIVE=0
CLIPBOARD_TEXT="${ORCHID_SMOKE_CLIPBOARD_TEXT:-orchid smoke test $(date -u +%Y-%m-%dT%H:%M:%SZ)}"

usage() {
  cat <<USAGE
Usage: $0 [--simulate-termux-failure]

Run Orchid's reproducibility smoke test across the declared control layers:
  1. render sops-backed local secrets
  2. verify Tailscale reachability
  3. verify ADB over Tailscale and adb-auto-enable Web status
  4. unlock Orchid through ADB if needed
  5. run ADB screenshot smoke
  6. verify or recover Termux SSH/tmux
  7. verify SSH shell, tmux, and clipboard bridge

Options:
  --simulate-termux-failure  intentionally stop Termux sshd/tmux and lock the
                             phone before validating recovery
USAGE
}

section() {
  printf '\n== %s ==\n' "$*"
}

run() {
  printf '+ %q' "$1"
  shift
  printf ' %q' "$@"
  printf '\n'
  "$@"
}

ssh_port_ok() {
  orchid_tcp_check "$ORCHID_SSH_HOST" "$ORCHID_SSH_PORT" 3 >/dev/null 2>&1 || \
    orchid_tcp_check "$ORCHID_SSH_FALLBACK_HOST" "$ORCHID_SSH_PORT" 3 >/dev/null 2>&1
}

recover_after_failed_simulation() {
  if [[ "$SIMULATE_TERMUX_FAILURE" == 1 && "$SIMULATED_FAILURE_ACTIVE" == 1 ]]; then
    echo
    echo "WARN: smoke exited while simulated Termux failure was active; attempting best-effort recovery..." >&2
    "$ORCHID_SCRIPT_DIR/recover-termux.sh" auto >/dev/null 2>&1 || true
  fi
}

trap recover_after_failed_simulation EXIT

case "${1:-}" in
  --simulate-termux-failure)
    SIMULATE_TERMUX_FAILURE=1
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

section "Render Orchid secrets"
run render-secrets "$ORCHID_SCRIPT_DIR/render-secrets.sh"

section "Tailscale reachability"
tailscale status | grep -E "($ORCHID_CURRENT_TAILSCALE_NAME|$ORCHID_CANONICAL_NAME|$ORCHID_TAILSCALE_DNS_NAME|$ORCHID_TAILSCALE_IP)"
tailscale ping --until-direct=false -c 2 "$ORCHID_TAILSCALE_DNS_NAME" || tailscale ping --until-direct=false -c 2 "$ORCHID_TAILSCALE_IP"

section "ADB over Tailscale"
orchid_adb_connect
orchid_adb_shell echo ok | grep -qx ok
run adb-status "$ORCHID_SCRIPT_DIR/adb-auto-enable-trial.sh" api-status

section "Unlock Orchid"
run unlock "$ORCHID_SCRIPT_DIR/unlock.sh"

section "ADB screenshot smoke"
run adb-smoke "$ORCHID_SCRIPT_DIR/adb-auto-enable-trial.sh" smoke

if [[ "$SIMULATE_TERMUX_FAILURE" == 1 ]]; then
  section "Simulate Termux long-idle failure"
  SIMULATED_FAILURE_ACTIVE=1
  if ssh_port_ok; then
    orchid_ssh_base "tmux kill-session -t '$ORCHID_TMUX_SESSION' 2>/dev/null || true; pkill sshd 2>/dev/null || true; true" || true
  else
    echo "SSH already unavailable; continuing with recovery validation."
  fi
  sleep 2
  orchid_adb_shell input keyevent KEYCODE_SLEEP >/dev/null 2>&1 || true
  sleep 1
fi

section "Termux SSH/tmux health"
if "$ORCHID_SCRIPT_DIR/check.sh"; then
  echo "Termux is already healthy."
else
  echo "Layered check failed; attempting Termux recovery via ADB..."
  run termux-recover "$ORCHID_SCRIPT_DIR/recover-termux.sh" auto
  run post-recovery-check "$ORCHID_SCRIPT_DIR/check.sh"
fi
SIMULATED_FAILURE_ACTIVE=0

section "Termux shell and tmux"
orchid_ssh_base 'set -e; echo "whoami=$(whoami)"; tmux ls'

section "Clipboard bridge"
run clipboard "$ORCHID_SCRIPT_DIR/send-clipboard.sh" "$CLIPBOARD_TEXT"

section "Final ADB status"
run adb-status "$ORCHID_SCRIPT_DIR/adb-auto-enable-trial.sh" api-status

echo
echo "OK: Orchid reproducibility smoke passed."
echo "Screenshot: $HOME/Downloads/orchid-adb-auto-test.png"
