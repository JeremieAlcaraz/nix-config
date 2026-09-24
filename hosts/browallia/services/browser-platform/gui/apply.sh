#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
GUI_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="${BROWALLIA_TARGET:-jeremie@browallia}"
CONFIRMATION=apply-browallia-gui
REMOTE_PAYLOAD=/tmp/browser-platform-gui

case "$MODE" in
  dry-run|apply) ;;
  *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;;
esac

# shellcheck source=/dev/null
source "$GUI_DIR/versions.env"
cat <<EOF
Browallia GUI convergence plan
  mode:          $MODE
  target:        $TARGET
  desktop:       Xfce 4.18 with D-Bus and GNOME keyring
  chrome:        Google Chrome Stable from the signed official APT repository
  KasmVNC:       $KASMVNC_VERSION / Debian Bookworm / SHA-256 pinned
  listener:      127.0.0.1:8443 HTTPS only
  CDP:           127.0.0.1:9222 only
  profile:       /var/lib/browser-platform/profiles/scraping
  publication:   excluded; Tailscale Serve and ACLs remain in infra #810
EOF

[[ "$MODE" == apply ]] || exit 0
[[ "${BROWALLIA_CONFIRM:-}" == "$CONFIRMATION" ]] || {
  echo "Refusing apply: set BROWALLIA_CONFIRM=$CONFIRMATION after reviewing the plan." >&2
  exit 1
}
command -v tailscale >/dev/null || { echo "tailscale CLI is required" >&2; exit 127; }

tailscale ssh "$TARGET" "sudo rm -rf '$REMOTE_PAYLOAD' && sudo install -d -m 0700 '$REMOTE_PAYLOAD'"
COPYFILE_DISABLE=1 tar --format=ustar -C "$GUI_DIR" -czf - \
  versions.env packages.txt remote-apply.sh config scripts systemd \
  | tailscale ssh "$TARGET" "sudo tar -xzf - -C '$REMOTE_PAYLOAD'"
tailscale ssh "$TARGET" "sudo bash '$REMOTE_PAYLOAD/remote-apply.sh' '$REMOTE_PAYLOAD'; rc=\$?; sudo rm -rf '$REMOTE_PAYLOAD'; exit \$rc"

printf '%s\n' 'Browallia GUI convergence complete.'
printf '%s\n' 'Viewer credentials remain root-only in /etc/browser-platform/kasmvnc-viewer.env.'
