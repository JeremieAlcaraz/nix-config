#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
case "$MODE" in
  dry-run|apply) ;;
  *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/bluebell/services/content-dev"

for file in bootstrap.sh runtime-versions.env check.sh; do
  [[ -f "$SERVICE_DIR/$file" ]] || { echo "missing content-dev declaration: $file" >&2; exit 1; }
done

cat <<EOF
Bluebell content-dev prerequisite plan
  mode:          $MODE
  target:        root@bluebell (Tailscale SSH)
  source:        $SERVICE_DIR
  runtime user:  contentdev
  mirror root:   /srv/j12zcontent/repo
  state root:    /var/lib/content-dev
  cache root:    /var/cache/content-dev
EOF

if [[ "$MODE" == dry-run ]]; then
  cat <<'EOF'
DRY RUN: no SSH connection, package installation, file copy, service restart or data mutation was performed.
The apply mode installs only checksum-pinned development prerequisites and creates reconstructible runtime directories.
EOF
  exit 0
fi

command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 1; }

# The quoted variables intentionally expand in the remote shell, not locally.
# shellcheck disable=SC2016
tar -C "$SERVICE_DIR" -cf - bootstrap.sh runtime-versions.env check.sh | \
  tailscale ssh root@bluebell \
    'set -euo pipefail; stage=$(mktemp -d); trap '\''rm -rf "$stage"'\'' EXIT; tar -C "$stage" -xf -; chmod 0755 "$stage/bootstrap.sh" "$stage/check.sh"; "$stage/bootstrap.sh"; "$stage/check.sh"'
