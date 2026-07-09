#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

fail=0
adb_ok=0
ssh_port_ok=0

good() { echo "OK: $*"; }
warn() { echo "WARN: $*"; }
bad() { echo "FAIL: $*"; fail=1; }

adb_grep_process() {
  local pattern="$1"
  orchid_adb_shell ps -A 2>/dev/null | grep -E "$pattern"
}

echo "== Orchid facts =="
echo "canonical: $ORCHID_CANONICAL_NAME"
echo "current tailscale name: $ORCHID_CURRENT_TAILSCALE_NAME"
echo "dns: $ORCHID_TAILSCALE_DNS_NAME"
echo "ip fallback: $ORCHID_TAILSCALE_IP"
echo "adb target: $ORCHID_ADB_TARGET (fallback: $ORCHID_ADB_FALLBACK_TARGET)"
echo "ssh target: $ORCHID_SSH_TARGET (fallback: $ORCHID_TERMUX_USER@$ORCHID_SSH_FALLBACK_HOST)"
echo "ssh key: $ORCHID_SSH_KEY"

echo
echo "== Tailscale status =="
if tailscale status | grep -E "($ORCHID_CURRENT_TAILSCALE_NAME|$ORCHID_CANONICAL_NAME|$ORCHID_TAILSCALE_IP)"; then
  good "Orchid is present in tailscale status"
else
  bad "Orchid not found in tailscale status"
fi

echo
echo "== Tailscale ping =="
if tailscale ping --until-direct=false -c 2 "$ORCHID_TAILSCALE_DNS_NAME"; then
  good "Tailscale can reach Orchid via MagicDNS ($ORCHID_TAILSCALE_DNS_NAME)"
elif tailscale ping --until-direct=false -c 2 "$ORCHID_TAILSCALE_IP"; then
  good "Tailscale can reach Orchid via IP fallback ($ORCHID_TAILSCALE_IP)"
else
  bad "Tailscale cannot reach Orchid via MagicDNS or IP fallback"
fi

echo
echo "== ADB over Tailscale =="
if orchid_adb_connect && orchid_adb_shell echo ok | grep -qx ok; then
  good "ADB shell works on $ORCHID_ADB_TARGET"
  adb_ok=1
else
  bad "ADB shell failed on $ORCHID_ADB_TARGET"
fi

if [[ "$adb_ok" == 1 ]]; then
  echo
  echo "== Android/Termux process layer =="
  if adb_grep_process 'com\.termux$|com\.termux '; then
    good "Termux app process is present"
  else
    warn "Termux app process is not present"
    fail=1
  fi

  if adb_grep_process 'sshd'; then
    good "Termux sshd process is present"
  else
    warn "Termux sshd process is not present"
    fail=1
  fi

  if adb_grep_process 'tmux'; then
    good "Termux tmux process is present"
  else
    warn "Termux tmux process is not present"
    fail=1
  fi

  echo
  echo "== Android lock state =="
  if orchid_adb_is_locked; then
    warn "screen/keyguard appears locked; UI-based Termux recovery requires unlock"
  else
    good "screen is not keyguard-locked"
  fi
fi

echo
echo "== SSH port =="
if orchid_tcp_check "$ORCHID_SSH_HOST" "$ORCHID_SSH_PORT" 3 || orchid_tcp_check "$ORCHID_SSH_FALLBACK_HOST" "$ORCHID_SSH_PORT" 3; then
  ssh_port_ok=1
else
  warn "SSH port $ORCHID_SSH_PORT is closed/refused; run: just orchid-termux-recover"
  fail=1
fi

echo
echo "== Termux SSH probes =="
if [[ ! -f "$ORCHID_SSH_KEY" ]]; then
  bad "SSH key not found: $ORCHID_SSH_KEY"
elif [[ "$ssh_port_ok" != 1 ]]; then
  warn "Skipping SSH probe because port $ORCHID_SSH_PORT is not reachable"
elif orchid_ssh_base 'set -e; echo "whoami=$(whoami)"; command -v termux-clipboard-set; command -v tmux; tmux ls 2>/dev/null || true'; then
  good "Termux SSH probe succeeded"
else
  bad "SSH auth or Termux probe failed"
fi

exit "$fail"
