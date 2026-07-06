#!/usr/bin/env bash
set -euo pipefail

ORCHID_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ORCHID_DIR="$(cd "$ORCHID_SCRIPT_DIR/.." && pwd)"
ORCHID_FACTS_FILE="${ORCHID_FACTS_FILE:-$ORCHID_DIR/facts.json}"

orchid_fact() {
  local key="$1"
  python3 - "$ORCHID_FACTS_FILE" "$key" <<'PY'
import json, sys
from pathlib import Path
facts = json.loads(Path(sys.argv[1]).read_text())
value = facts
for part in sys.argv[2].split('.'):
    value = value[part]
print(value)
PY
}

orchid_expand_path() {
  local p="$1"
  case "$p" in
    \~/*) printf '%s/%s\n' "$HOME" "${p#\~/}" ;;
    *) printf '%s\n' "$p" ;;
  esac
}

ORCHID_CANONICAL_NAME="${ORCHID_CANONICAL_NAME:-$(orchid_fact canonical_name)}"
ORCHID_CURRENT_TAILSCALE_NAME="${ORCHID_CURRENT_TAILSCALE_NAME:-$(orchid_fact current_tailscale_name)}"
ORCHID_TAILSCALE_IP="${ORCHID_TAILSCALE_IP:-$(orchid_fact tailscale_ip)}"
ORCHID_TERMUX_USER="${ORCHID_TERMUX_USER:-$(orchid_fact termux_user)}"
ORCHID_SSH_PORT="${ORCHID_SSH_PORT:-$(orchid_fact ssh_port)}"
ORCHID_TMUX_SESSION="${ORCHID_TMUX_SESSION:-$(orchid_fact tmux_session)}"
ORCHID_SSH_KEY="$(orchid_expand_path "${ORCHID_SSH_KEY:-$(orchid_fact ssh_key_default)}")"
ORCHID_SSH_HOST="${ORCHID_SSH_HOST:-$ORCHID_TAILSCALE_IP}"
ORCHID_SSH_TARGET="${ORCHID_SSH_TARGET:-$ORCHID_TERMUX_USER@$ORCHID_SSH_HOST}"
ORCHID_ADB_TARGET="${ORCHID_ADB_TARGET:-$ORCHID_TAILSCALE_IP:$(orchid_fact adb_auto_enable.adb_tcp_port)}"
ORCHID_ADB_PACKAGE="${ORCHID_ADB_PACKAGE:-$(orchid_fact adb_auto_enable.package)}"
ORCHID_ADB_WEB_URL="${ORCHID_ADB_AUTO_ENABLE_WEB_URL:-http://$ORCHID_TAILSCALE_IP:$(orchid_fact adb_auto_enable.web_port)}"

orchid_tcp_check() {
  local host="$1"
  local port="$2"
  local timeout_seconds="${3:-3}"
  python3 - "$host" "$port" "$timeout_seconds" <<'PY'
import socket
import sys

host = sys.argv[1]
port = int(sys.argv[2])
timeout_seconds = float(sys.argv[3])

try:
    with socket.create_connection((host, port), timeout_seconds):
        print(f"OK: {host}:{port} is reachable")
except OSError as exc:
    print(f"FAIL: {host}:{port} is not reachable: {exc}", file=sys.stderr)
    raise SystemExit(1)
PY
}

orchid_ssh_base() {
  ssh -i "$ORCHID_SSH_KEY" \
    -p "$ORCHID_SSH_PORT" \
    -o BatchMode=yes \
    -o ConnectTimeout=5 \
    -o StrictHostKeyChecking=accept-new \
    "$ORCHID_SSH_TARGET" \
    "$@"
}

orchid_require_adb() {
  command -v adb >/dev/null 2>&1 || {
    echo "adb is required. Install android-platform-tools first." >&2
    return 1
  }
}

orchid_adb_connect() {
  orchid_require_adb || return 1
  adb connect "$ORCHID_ADB_TARGET" >/dev/null || true
}

orchid_adb() {
  adb -s "$ORCHID_ADB_TARGET" "$@"
}

orchid_adb_shell() {
  orchid_adb shell "$@"
}

orchid_adb_is_locked() {
  local dump
  dump="$(orchid_adb_shell dumpsys window 2>/dev/null || true)"
  grep -qE 'mDreamingLockscreen=true|mInputRestricted=true' <<<"$dump"
}
