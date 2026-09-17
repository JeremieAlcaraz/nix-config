#!/usr/bin/env bash
# shellcheck disable=SC2016 # Single-quoted programs are evaluated intentionally on Heather.
set -euo pipefail

MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: deploy-live.sh [dry-run|apply]" >&2; exit 2 ;; esac
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
DIR="$ROOT/hosts/heather/services/mimihome"
REMOTE_HOST="${HEATHER_TAILSCALE_TARGET:-root@heather}"
MIRROR_PROFILE="$ROOT/hosts/marigold/services/mimihome-sync/live-mirror.json"
files=(runtime-versions.conf runtime.env.template npmrc.public models.json settings.json install-runtime.sh apply-runtime.sh check-runtime.sh mimihome.service)

for file in "${files[@]}"; do
  [[ -f "$DIR/$file" ]] || { echo "missing runtime declaration: $DIR/$file" >&2; exit 1; }
done

cat <<EOF
Heather Mimihome runtime plan
  mode:       $MODE
  source:     /srv/mimihome/repo (existing Mutagen mirror)
  tools:      pinned Node, pnpm, Process Compose and PocketBase under /opt/infra/mimihome
  cache:      dependencies under /var/cache/mimihome
  state:      empty runtime boundary under /var/lib/mimihome (no migration or restore)
  listeners:  PocketBase 127.0.0.1:8090, assistant 127.0.0.1:8091, Vite 127.0.0.1:5173
  supervisor: systemd -> Process Compose

No PocketBase migration, backup, Tailscale Serve, Proxmox or Notion mutation is included.
EOF

if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: no SSH, package download, dependency install, systemd or runtime mutation was performed."
  exit 0
fi

"$ROOT/ops/mutagen/live-mirror/live-mirror.sh" "$MIRROR_PROFILE" check
command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 127; }
tailscale ssh "$REMOTE_HOST" 'set -e; for credential in model-api-key bootstrap-email bootstrap-password mimiremind.env; do test -s "/etc/mimihome/$credential"; test "$(stat -c '\''%U:%G:%a'\'' "/etc/mimihome/$credential")" = root:root:600; done; grep -Fxq '\''MIMIREMIND_URL=https://host.tailnet.example'\'' /etc/mimihome/mimiremind.env; grep -Eq '\''^MIMIREMIND_API_TOKEN=mmr_[A-Za-z0-9_-]+$'\'' /etc/mimihome/mimiremind.env' || {
  echo "missing or unsafe Mimihome credentials; install the reviewed Clover, auto-session and MimiRemind credentials first" >&2
  exit 1
}

COPYFILE_DISABLE=1 tar -C "$DIR" -czf - "${files[@]}" | \
  tailscale ssh "$REMOTE_HOST" \
  'set -euo pipefail; stage=$(mktemp -d); trap '\''rm -rf "$stage"'\'' EXIT; tar --no-same-owner -xzf - -C "$stage"; chmod 0755 "$stage/apply-runtime.sh"; "$stage/apply-runtime.sh" "$stage"'
