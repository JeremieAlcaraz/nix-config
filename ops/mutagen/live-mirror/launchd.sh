#!/usr/bin/env bash
set -euo pipefail

PROFILE="${1:-}"
MODE="${2:-dry-run}"
[[ -n "$PROFILE" ]] || { echo "usage: $0 <profile.json> [dry-run|check|apply|remove]" >&2; exit 2; }
[[ "$MODE" == dry-run || "$MODE" == check || "$MODE" == apply || "$MODE" == remove ]] || {
  echo "usage: $0 <profile.json> [dry-run|check|apply|remove]" >&2
  exit 2
}
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "$ROOT/lib.sh"
live_mirror_load_profile "$PROFILE"
# shellcheck disable=SC1091
source "$ROOT/runtime-versions.env"
CONTROLLER="$ROOT/live-mirror.sh"
MUTAGEN_BIN_DIR="${LIVE_MIRROR_INSTALL_ROOT:-$HOME/.local/libexec/live-mirror/mutagen/$MUTAGEN_VERSION}/bin"
PLIST="$HOME/Library/LaunchAgents/$LIVE_MIRROR_LAUNCH_AGENT_LABEL.plist"
TEMPLATE="$ROOT/com.jeremiealcaraz.live-mirror.plist.template"
DOMAIN="gui/$(id -u)"

lint_plist() {
  if command -v plutil >/dev/null 2>&1; then
    plutil -lint "$1" >/dev/null
  else
    python3 - "$1" <<'PY'
import plistlib
import sys
with open(sys.argv[1], "rb") as handle:
    plistlib.load(handle)
PY
  fi
}

render() {
  local destination="$1"
  python3 - "$TEMPLATE" "$destination" "$CONTROLLER" "$LIVE_MIRROR_PROFILE" "$HOME" "$MUTAGEN_BIN_DIR" "$LIVE_MIRROR_LOG_DIRECTORY" "$LIVE_MIRROR_LAUNCH_AGENT_LABEL" <<'PY'
from pathlib import Path
import sys
source, destination, controller, profile, home, bin_dir, log_dir, label = sys.argv[1:]
text = Path(source).read_text()
for token, value in {
    "__CONTROLLER__": controller,
    "__PROFILE__": profile,
    "__HOME__": home,
    "__MUTAGEN_BIN_DIR__": bin_dir,
    "__LOG_DIR__": log_dir,
    "__LABEL__": label,
}.items():
    text = text.replace(token, value)
Path(destination).write_text(text)
PY
  lint_plist "$destination"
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
  launchctl print "$DOMAIN/$LIVE_MIRROR_LAUNCH_AGENT_LABEL" >/dev/null
  printf 'live-mirror LaunchAgent check OK: %s\n' "$LIVE_MIRROR_LAUNCH_AGENT_LABEL"
}

cat <<EOF
Live-mirror LaunchAgent
  mode:        $MODE
  profile:     $LIVE_MIRROR_ID
  label:       $LIVE_MIRROR_LAUNCH_AGENT_LABEL
  controller:  $CONTROLLER
  plist:       $PLIST
  logs:        $LIVE_MIRROR_LOG_DIRECTORY
EOF
if [[ "$MODE" == apply ]]; then
  live_mirror_assert_active_profile
  if [[ "$(uname -s)" == Darwin ]]; then
    python3 "$ROOT/../../../hosts/marigold/services/todoux/manage.py" guard-legacy --label "$LIVE_MIRROR_LAUNCH_AGENT_LABEL"
  fi
fi

case "$MODE" in
  dry-run)
    temp="$(mktemp)"
    trap 'rm -f "$temp"' EXIT
    render "$temp"
    echo "DRY RUN: plist renders and validates; launchd was not modified."
    ;;
  check) check ;;
  apply)
    install -d -m 0755 "$HOME/Library/LaunchAgents" "$LIVE_MIRROR_LOG_DIRECTORY" "$LIVE_MIRROR_STATE_ROOT"
    temp="$(mktemp)"
    trap 'rm -f "$temp"' EXIT
    render "$temp"
    install -m 0644 "$temp" "$PLIST"
    launchctl bootout "$DOMAIN/$LIVE_MIRROR_LAUNCH_AGENT_LABEL" >/dev/null 2>&1 || true
    launchctl bootstrap "$DOMAIN" "$PLIST"
    launchctl enable "$DOMAIN/$LIVE_MIRROR_LAUNCH_AGENT_LABEL"
    launchctl kickstart -k "$DOMAIN/$LIVE_MIRROR_LAUNCH_AGENT_LABEL"
    check
    ;;
  remove)
    launchctl bootout "$DOMAIN/$LIVE_MIRROR_LAUNCH_AGENT_LABEL" >/dev/null 2>&1 || true
    rm -f "$PLIST"
    echo "LaunchAgent removed; Mutagen session, state and beta contents were left intact."
    ;;
esac
