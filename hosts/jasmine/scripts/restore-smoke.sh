#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"; CONFIRM="${2:-}"
if [[ "$MODE" = dry-run ]]; then echo 'DRY RUN: restore latest encrypted snapshot under /var/tmp, validate PocketBase archive, preserve live data, restart service and clean up.'; exit 0; fi
[[ "$MODE" = apply && "$CONFIRM" = jasmine ]] || { echo 'apply requires exact confirmation: jasmine' >&2; exit 2; }
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
tailscale ssh root@jasmine 'bash -s' <<'REMOTE'
set -euo pipefail
# shellcheck disable=SC1091
source /etc/mimirelation/mimirelation-restic-backup.conf
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG HOME XDG_CACHE_HOME
before=$(sha256sum /var/lib/mimirelation/pb_data/data.db | awk '{print $1}')
root=$(mktemp -d /var/tmp/mimirelation-restore-smoke.XXXXXX); trap 'rm -rf "$root"' EXIT
snapshot=$(restic snapshots --latest 1 --host jasmine --tag mimirelation --json | jq -er '.[0].id')
restic restore "$snapshot" --target "$root"
archive="$root/var/lib/mimirelation-backup/source/mimirelation-pocketbase.tar.gz"
/opt/infra/mimirelation/node/bin/node /srv/mimirelation/repo/scripts/validate-pocketbase-snapshot.mjs --archive "$archive" >/dev/null
[[ "$(sha256sum /var/lib/mimirelation/pb_data/data.db | awk '{print $1}')" = "$before" ]]
systemctl restart mimirelation.service
for _ in $(seq 1 60); do curl -fsS --max-time 2 http://127.0.0.1:8170/api/health >/dev/null 2>&1 && break; sleep 1; done
curl -fsS --max-time 5 http://127.0.0.1:8170/api/health >/dev/null
printf 'MimiRelation isolated restore smoke passed snapshot=%s\n' "${snapshot:0:12}"
REMOTE
"$ROOT/hosts/jasmine/scripts/check.sh"
