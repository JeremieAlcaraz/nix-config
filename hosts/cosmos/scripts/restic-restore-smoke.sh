#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRM="${2:-}"
[[ "$MODE" == dry-run || "$MODE" == apply ]] || { echo "usage: $0 [dry-run|apply] [cosmos]" >&2; exit 2; }
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
VALIDATOR="$ROOT/hosts/cosmos/services/oss/backup/validate-restored-backup.py"

cat <<EOF
Cosmos OSS Restic recovery proof
  mode: $MODE
  source: /opt/daisy-apps/oss/data
  repository: rclone:gdrive_capsule:oss
  restore: isolated /var/tmp directory
  active data: never replaced
EOF
if [[ "$MODE" == dry-run ]]; then
  echo 'DRY RUN: no service, backup, restore, archive or data mutation.'
  exit 0
fi
[[ "$CONFIRM" == cosmos ]] || { echo 'apply requires exact confirmation: cosmos' >&2; exit 2; }
[[ -f "$VALIDATOR" ]]

restart=0
restart_services() {
  if [[ "$restart" = 1 ]]; then
    tailscale ssh root@cosmos 'systemctl start oss.service oss-ops.service' >/dev/null 2>&1 || true
  fi
}
trap restart_services EXIT

tailscale ssh root@cosmos 'set -euo pipefail; systemctl is-active --quiet oss.service; ! systemctl is-active --quiet oss-live.service; systemctl stop oss.service oss-ops.service; ! ss -ltnH "( sport = :3010 )" | grep -q .; ! ss -ltnH "( sport = :8788 )" | grep -q .'
restart=1

tailscale ssh root@cosmos "/opt/daisy-apps/_shared/restic-trigger.sh oss 1800 5"

COPYFILE_DISABLE=1 tar -C "$(dirname "$VALIDATOR")" -czf - "$(basename "$VALIDATOR")" | \
  tailscale ssh root@cosmos 'set -euo pipefail; install -d -m 0700 /var/tmp/oss-restore-validator; tar -xzf - -C /var/tmp/oss-restore-validator; chmod 0700 /var/tmp/oss-restore-validator/validate-restored-backup.py'

tailscale ssh root@cosmos 'bash -s' <<'REMOTE'
set -euo pipefail
export RESTIC_PASSWORD_FILE=/root/.config/restic/password
repo=rclone:gdrive_capsule:oss
live=/opt/daisy-apps/oss/data
before=$(sha256sum "$live/pb_data/data.db" | awk '{print $1}')
restore=$(mktemp -d /var/tmp/oss-restic-restore.XXXXXX)
cleanup(){ rm -rf "$restore" /var/tmp/oss-restore-validator; }
trap cleanup EXIT
snapshot=$(restic snapshots --no-lock --repo "$repo" --host cosmos --tag oss --latest 1 --json | jq -er '.[0].id')
restic restore "$snapshot" --repo "$repo" --target "$restore"
restored="$restore/opt/daisy-apps/oss/data"
validation=$(/var/tmp/oss-restore-validator/validate-restored-backup.py "$restored")
jq -e '.status=="ok" and .has_items_collection==true and .table_count>0' <<<"$validation" >/dev/null
[[ "$(sha256sum "$live/pb_data/data.db" | awk '{print $1}')" = "$before" ]]
[[ "$(find "$restored" -type f | wc -l | tr -d ' ')" = "$(find "$live" -type f | wc -l | tr -d ' ')" ]]
rm -f /var/tmp/oss-pre-cutover-*.tar.gz /var/tmp/oss-pre-cutover-*.tar.gz.sha256
printf 'OSS isolated Restic restore passed snapshot=%s\n' "${snapshot:0:12}"
REMOTE

# shellcheck disable=SC2016 # Evaluated on Cosmos.
tailscale ssh root@cosmos 'set -euo pipefail; systemctl start oss.service oss-ops.service; for _ in $(seq 1 60); do if curl -fsS --max-time 2 http://127.0.0.1:3010/api/health >/dev/null 2>&1 && curl -fsS --max-time 2 http://127.0.0.1:8788/health >/dev/null 2>&1; then exit 0; fi; sleep 1; done; exit 1'
restart=0
"$ROOT/hosts/cosmos/scripts/check.sh"
