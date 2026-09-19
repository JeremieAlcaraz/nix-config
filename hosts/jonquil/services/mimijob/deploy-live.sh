#!/usr/bin/env bash
# shellcheck disable=SC2016 # Single-quoted programs are evaluated intentionally on Jonquil.
set -euo pipefail

MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: deploy-live.sh [dry-run|apply]" >&2; exit 2 ;; esac
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
DIR="$ROOT/hosts/jonquil/services/mimijob"
REMOTE_HOST="${JONQUIL_TAILSCALE_TARGET:-root@jonquil}"
MIRROR_PROFILE="$ROOT/hosts/marigold/services/mimijob-sync/live-mirror.json"
files=(runtime-versions.conf runtime.env.template npmrc.public models.json settings.json install-runtime.sh apply-runtime.sh check-runtime.sh mimijob.service)

for file in "${files[@]}"; do
  [[ -f "$DIR/$file" ]] || { echo "missing runtime declaration: $DIR/$file" >&2; exit 1; }
done

cat <<EOF
Jonquil Mimijob runtime plan
  mode:       $MODE
  source:     /srv/mimijob/repo (existing Mutagen mirror)
  tools:      pinned Node, pnpm, Process Compose and PocketBase under /opt/infra/mimijob
  cache:      dependencies under /var/cache/mimijob
  state:      empty runtime boundary under /var/lib/mimijob (no migration or restore)
  credential: Clover key and owner auto-session via systemd LoadCredential
  listeners:  PocketBase 127.0.0.1:8092, assistant 127.0.0.1:8093, Vite 127.0.0.1:5174
  supervisor: systemd -> Process Compose

No PocketBase migration, personal-data import, backup, Tailscale Serve, Proxmox or Notion mutation is included.
EOF

if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: no SSH, package download, dependency install, systemd or runtime mutation was performed."
  exit 0
fi

"$ROOT/ops/mutagen/live-mirror/live-mirror.sh" "$MIRROR_PROFILE" check
command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 127; }
tailscale ssh "$REMOTE_HOST" 'set -e; for credential in model-api-key bootstrap-email bootstrap-password; do test -s "/etc/mimijob/$credential"; test "$(stat -c '\''%U:%G:%a'\'' "/etc/mimijob/$credential")" = root:root:600; done' || {
  echo "missing or unsafe Mimijob credentials; install the reviewed Clover and auto-session credentials first" >&2
  exit 1
}

COPYFILE_DISABLE=1 tar -C "$DIR" -czf - "${files[@]}" | \
  tailscale ssh "$REMOTE_HOST" \
  'set -euo pipefail; stage=$(mktemp -d); trap '\''rm -rf "$stage"'\'' EXIT; tar --no-same-owner -xzf - -C "$stage"; chmod 0755 "$stage/apply-runtime.sh"; "$stage/apply-runtime.sh" "$stage"'
