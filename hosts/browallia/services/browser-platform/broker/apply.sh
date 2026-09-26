#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
BROKER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE="${BROWSER_BROKER_SOURCE:-$HOME/c/browser-broker}"
TARGET="${BROWALLIA_TARGET:-jeremie@browallia}"
CONFIRMATION=apply-browallia-broker
REMOTE_PAYLOAD=/tmp/browser-platform-broker

case "$MODE" in
  dry-run|apply) ;;
  *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;;
esac

# shellcheck source=/dev/null
source "$BROKER_DIR/versions.env"
commit="$(git -C "$SOURCE" rev-parse --verify HEAD 2>/dev/null || printf unknown)"
cat <<EOF
Browallia Browser Broker convergence plan
  mode:          $MODE
  target:        $TARGET
  source:        $SOURCE
  source commit: $commit
  Node:          $NODE_VERSION / linux-x64 / SHA-256 pinned
  listener:      127.0.0.1:7333 HTTP only
  state:         /var/lib/browser-broker
  service:       browser-broker.service
  capabilities:  persistent Agent Browser, scoped commands and disposable e2e contexts
EOF

[[ "$MODE" == apply ]] || exit 0
[[ "${BROWALLIA_CONFIRM:-}" == "$CONFIRMATION" ]] || {
  echo "Refusing apply: set BROWALLIA_CONFIRM=$CONFIRMATION after reviewing the plan." >&2
  exit 1
}
[[ -f "$SOURCE/package-lock.json" && -f "$SOURCE/src/index.ts" ]] || {
  echo "Browser Broker source is incomplete: $SOURCE" >&2
  exit 1
}
command -v tailscale >/dev/null || { echo "tailscale CLI is required" >&2; exit 127; }

(
  cd "$SOURCE"
  npm ci
  npm run check
  npm run build
)

tailscale ssh "$TARGET" "sudo rm -rf '$REMOTE_PAYLOAD' && sudo install -d -m 0700 '$REMOTE_PAYLOAD/release'"
COPYFILE_DISABLE=1 tar --format=ustar -C "$BROKER_DIR" -czf - \
  versions.env remote-apply.sh systemd \
  | tailscale ssh "$TARGET" "sudo tar -xzf - -C '$REMOTE_PAYLOAD'"
COPYFILE_DISABLE=1 tar --format=ustar -C "$SOURCE" -czf - \
  package.json package-lock.json README.md docs dist \
  | tailscale ssh "$TARGET" "sudo tar -xzf - -C '$REMOTE_PAYLOAD/release'"
tailscale ssh "$TARGET" "sudo bash '$REMOTE_PAYLOAD/remote-apply.sh' '$REMOTE_PAYLOAD' '$commit'; rc=\$?; sudo rm -rf '$REMOTE_PAYLOAD'; exit \$rc"

printf '%s\n' 'Browallia Browser Broker convergence complete.'
