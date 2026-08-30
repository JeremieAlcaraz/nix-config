#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
[[ "$MODE" == dry-run || "$MODE" == check || "$MODE" == apply || "$MODE" == remove ]] || {
  echo "usage: $0 [dry-run|check|apply|remove]" >&2
  exit 2
}
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LABEL="com.jeremiealcaraz.mimibook-sync"
CONTROLLER="$ROOT/mimibook-sync.sh"
MUTAGEN_BIN_DIR="${MIMIBOOK_SYNC_INSTALL_ROOT:-$HOME/.local/libexec/mimibook-sync}/bin"
LOG_DIR="${MIMIBOOK_SYNC_LOG_DIR:-$HOME/.local/log/mimibook-sync}"
STATE_DIR="${MIMIBOOK_SYNC_STATE_DIR:-$HOME/.local/state/mimibook-sync}"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
TEMPLATE="$ROOT/$LABEL.plist.template"
DOMAIN="gui/$(id -u)"

render() {
  local destination="$1"
  python3 - "$TEMPLATE" "$destination" "$CONTROLLER" "$HOME" "$MUTAGEN_BIN_DIR" "$LOG_DIR" <<'PY'
from pathlib import Path
import sys
source, destination, controller, home, bin_dir, log_dir = sys.argv[1:]
text = Path(source).read_text()
for token, value in {
    "__CONTROLLER__": controller,
    "__HOME__": home,
    "__MUTAGEN_BIN_DIR__": bin_dir,
    "__LOG_DIR__": log_dir,
}.items():
    text = text.replace(token, value)
Path(destination).write_text(text)
PY
  plutil -lint "$destination" >/dev/null
}

check() {
  [[ -f "$PLIST" ]] || { echo "LaunchAgent plist is not installed: $PLIST" >&2; exit 1; }
  local expected
  expected="$(mktemp)"
  render "$expected"
  if ! cmp -s "$expected" "$PLIST"; then
    rm -f "$expected"
    echo "installed LaunchAgent plist is stale" >&2
    exit 1
  fi
  rm -f "$expected"
  launchctl print "$DOMAIN/$LABEL" >/dev/null
  printf 'mimibook-sync LaunchAgent check OK: %s\n' "$LABEL"
}

cat <<EOF
Mimibook sync LaunchAgent
  mode:        $MODE
  label:       $LABEL
  controller:  $CONTROLLER
  plist:       $PLIST
  logs:        $LOG_DIR
EOF

case "$MODE" in
  dry-run)
    temp="$(mktemp)"
    trap 'rm -f "$temp"' EXIT
    render "$temp"
    echo "DRY RUN: plist renders and validates; launchd was not modified."
    ;;
  check)
    check
    ;;
  apply)
    install -d -m 0755 "$HOME/Library/LaunchAgents" "$LOG_DIR" "$STATE_DIR"
    temp="$(mktemp)"
    trap 'rm -f "$temp"' EXIT
    render "$temp"
    install -m 0644 "$temp" "$PLIST"
    launchctl bootout "$DOMAIN/$LABEL" >/dev/null 2>&1 || true
    launchctl bootstrap "$DOMAIN" "$PLIST"
    launchctl enable "$DOMAIN/$LABEL"
    launchctl kickstart -k "$DOMAIN/$LABEL"
    check
    ;;
  remove)
    launchctl bootout "$DOMAIN/$LABEL" >/dev/null 2>&1 || true
    rm -f "$PLIST"
    echo "LaunchAgent removed; Mutagen session and mirror contents were left intact."
    ;;
esac
