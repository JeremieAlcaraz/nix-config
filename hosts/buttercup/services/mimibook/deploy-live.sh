#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: deploy-live.sh [dry-run|apply]" >&2; exit 2 ;; esac
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/buttercup/services/mimibook"
PROFILE="$ROOT/hosts/marigold/services/mimibook-sync/live-mirror.json"
REMOTE_HOST="${BUTTERCUP_TAILSCALE_TARGET:-root@buttercup}"
REMOTE_ROOT="/opt/infra/mimibook"
LOCAL_SOURCE_ROOT="${MIMIBOOK_LOCAL_SOURCE_ROOT:-$HOME/c/mimibook}"
[[ -d "$LOCAL_SOURCE_ROOT/.git" ]] || { echo "missing canonical Mimibook checkout: $LOCAL_SOURCE_ROOT" >&2; exit 1; }
SOURCE_COMMIT="$(git -C "$LOCAL_SOURCE_ROOT" rev-parse HEAD)"
[[ "$SOURCE_COMMIT" =~ ^[0-9a-f]{40}$|^[0-9a-f]{64}$ ]] || { echo "invalid canonical source commit" >&2; exit 1; }
FILES=(runtime-versions.conf npmrc.public check-package-managers.py converge-cache.sh install-runtime.sh mimibook.service check.sh smoke.sh)

for file in "${FILES[@]}"; do [[ -f "$SERVICE_DIR/$file" ]] || { echo "missing runtime declaration: $file" >&2; exit 1; }; done
[[ -f "$PROFILE" ]] || { echo "missing Mimibook mirror profile" >&2; exit 1; }

cat <<EOF
Buttercup Mimibook live-runtime plan
  mode:        $MODE
  host:        buttercup (CT 156)
  source:      /srv/mimibook/repo (existing Mutagen mirror)
  source ref:  $SOURCE_COMMIT
  supervisor:  systemd -> Process Compose -> Hono watch + two Vite HMR + proxy
  listeners:   127.0.0.1:8765,8766,5173,5174
  state:       /var/lib/mimibook
  cache:       /var/cache/mimibook
  chat AI:     disabled

No Git clone, source artifact, Tailscale Serve, Notion or backup mutation is included.
EOF

if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: no SSH, package installation, systemd or runtime mutation occurred."
  exit 0
fi

command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 127; }
"$ROOT/ops/mutagen/live-mirror/live-mirror.sh" "$PROFILE" check

COPYFILE_DISABLE=1 tar -C "$SERVICE_DIR" -czf - "${FILES[@]}" | \
  tailscale ssh "$REMOTE_HOST" "set -euo pipefail; install -d -m 0755 -o root -g root '$REMOTE_ROOT'; tar --no-same-owner -xzf - -C '$REMOTE_ROOT'; printf 'PDF_REVIEW_SOURCE_COMMIT=%s\n' '$SOURCE_COMMIT' > '$REMOTE_ROOT/source.env'; chown root:root '$REMOTE_ROOT/source.env' '$REMOTE_ROOT'/runtime-versions.conf '$REMOTE_ROOT'/npmrc.public '$REMOTE_ROOT'/install-runtime.sh '$REMOTE_ROOT'/mimibook.service '$REMOTE_ROOT'/check.sh '$REMOTE_ROOT'/smoke.sh; chmod 0644 '$REMOTE_ROOT'/source.env '$REMOTE_ROOT'/runtime-versions.conf '$REMOTE_ROOT'/npmrc.public '$REMOTE_ROOT'/mimibook.service; chmod 0755 '$REMOTE_ROOT'/install-runtime.sh '$REMOTE_ROOT'/check.sh '$REMOTE_ROOT'/smoke.sh; '$REMOTE_ROOT/install-runtime.sh'; install -m 0644 -o root -g root '$REMOTE_ROOT/mimibook.service' /etc/systemd/system/mimibook.service; systemctl daemon-reload; systemctl enable mimibook.service >/dev/null; systemctl restart mimibook.service; for i in \$(seq 1 120); do if '$REMOTE_ROOT/check.sh' >/tmp/mimibook-check.log 2>&1; then cat /tmp/mimibook-check.log; exit 0; fi; sleep 1; done; cat /tmp/mimibook-check.log >&2; journalctl -u mimibook.service -n 120 --no-pager >&2; exit 1"
