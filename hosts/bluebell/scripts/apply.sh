#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
case "$MODE" in
  dry-run|prerequisites|apply) ;;
  *) echo "Usage: apply.sh [dry-run|prerequisites|apply]" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/bluebell/services/content"

for file in \
  bootstrap.sh runtime-versions.env check-prerequisites.sh \
  apply-runtime.sh content.conf content.service check.sh smoke.sh; do
  [[ -f "$SERVICE_DIR/$file" ]] || { echo "missing content declaration: $file" >&2; exit 1; }
done

cat <<EOF
Bluebell persistent content runtime plan
  mode:          $MODE
  target:        root@bluebell (Tailscale SSH)
  source:        $SERVICE_DIR
  runtime user:  contentdev
  mirror root:   /srv/j12zcontent/repo
  state root:    /var/lib/content
  cache root:    /var/cache/content
  backend:       127.0.0.1:3333 (loopback only)
  browser UI:    https://host.tailnet.example (svc:content)
  supervisor:    systemd -> Process Compose -> Air + Vite
EOF

if [[ "$MODE" == dry-run ]]; then
  cat <<'EOF'
DRY RUN: no SSH connection, package installation, dependency convergence, service enablement or restart was performed.
Use `prerequisites` only during first reconstruction before #722. Normal `apply` requires the Mutagen marker, flushes the one-way replica, converges remote dependencies, validates systemd and Process Compose, and enables the runtime.
EOF
  exit 0
fi

command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 1; }

if [[ "$MODE" == prerequisites ]]; then
  archive="$(mktemp)"
  trap 'rm -f "$archive"' EXIT
  tar -C "$SERVICE_DIR" -cf "$archive" bootstrap.sh runtime-versions.env check-prerequisites.sh
  # The quoted variables intentionally expand in the remote shell, not locally.
  # shellcheck disable=SC2016
  tailscale ssh root@bluebell \
    'set -euo pipefail; stage=$(mktemp -d); trap '\''rm -rf "$stage"'\'' EXIT; tar -C "$stage" -xf -; chmod 0755 "$stage/bootstrap.sh" "$stage/check-prerequisites.sh"; "$stage/bootstrap.sh"; "$stage/check-prerequisites.sh"' \
    < "$archive"
  exit 0
fi

"$ROOT/ops/mutagen/live-mirror/live-mirror.sh" \
  "$ROOT/hosts/marigold/services/content-sync/live-mirror.json" flush
"$ROOT/ops/mutagen/live-mirror/live-mirror.sh" \
  "$ROOT/hosts/marigold/services/content-sync/live-mirror.json" check

archive="$(mktemp)"
trap 'rm -f "$archive"' EXIT
tar -C "$SERVICE_DIR" -cf "$archive" \
  bootstrap.sh runtime-versions.env check-prerequisites.sh \
  apply-runtime.sh content.conf content.service check.sh smoke.sh
# The quoted variables intentionally expand in the remote shell, not locally.
# shellcheck disable=SC2016
tailscale ssh root@bluebell \
  'set -euo pipefail; stage=$(mktemp -d); trap '\''rm -rf "$stage"'\'' EXIT; tar -C "$stage" -xf -; chmod 0755 "$stage/bootstrap.sh" "$stage/check-prerequisites.sh" "$stage/apply-runtime.sh" "$stage/check.sh" "$stage/smoke.sh"; "$stage/bootstrap.sh"; "$stage/apply-runtime.sh"; "$stage/check.sh" local' \
  < "$archive"
