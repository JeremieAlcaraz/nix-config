#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo 'Usage: deploy-backup-status-metrics.sh [dry-run|apply] [daisy]' >&2
}

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in dry-run|apply) ;; *) usage; exit 2 ;; esac
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
TARGET="${DAISY_METRICS_SSH_TARGET:-root@daisy}"
SCRIPT="$ROOT/hosts/daisy/scripts/backup-status-metrics.sh"
SERVICE="$ROOT/hosts/daisy/systemd/daisy-backup-status-metrics.service"
TIMER="$ROOT/hosts/daisy/systemd/daisy-backup-status-metrics.timer"
NODE_DEFAULT="$ROOT/hosts/daisy/config/prometheus-node-exporter.default"
INVENTORY="$ROOT/hosts/daisy/generated/backup-inventory.tsv"

for file in "$SCRIPT" "$SERVICE" "$TIMER" "$NODE_DEFAULT" "$INVENTORY"; do
  [[ -s "$file" ]] || { echo "missing deployment input: $file" >&2; exit 1; }
done

cat <<EOF
Daisy backup metrics deployment plan
  target:    $TARGET
  collector: $SCRIPT
  inventory: inventory-derived $(wc -l <"$INVENTORY" | tr -d ' ') rows
  service:   daisy-backup-status-metrics.service
  timer:     daisy-backup-status-metrics.timer
  mutation:  install collector files, reload systemd, run one collection
EOF

if [[ "$MODE" == dry-run ]]; then
  echo 'DRY RUN: no SSH connection or runtime mutation was performed.'
  exit 0
fi
[[ "$CONFIRMATION" == daisy ]] || { echo 'apply requires exact confirmation: deploy-backup-status-metrics.sh apply daisy' >&2; exit 2; }

install_remote() {
  local source="$1" destination="$2" mode="$3"
  ssh -o BatchMode=yes -o ConnectTimeout=10 "$TARGET" \
    "set -euo pipefail; install -d -m 0755 '$(dirname "$destination")'; tmp=\$(mktemp '${destination}.XXXXXX'); trap 'rm -f \"\$tmp\"' EXIT; cat >\"\$tmp\"; chmod '$mode' \"\$tmp\"; mv -f \"\$tmp\" '$destination'; trap - EXIT" \
    <"$source"
}

install_remote "$INVENTORY" /etc/daisy/backup-inventory.tsv 0644
install_remote "$SCRIPT" /usr/local/sbin/daisy-backup-status-metrics 0755
install_remote "$SERVICE" /etc/systemd/system/daisy-backup-status-metrics.service 0644
install_remote "$TIMER" /etc/systemd/system/daisy-backup-status-metrics.timer 0644
install_remote "$NODE_DEFAULT" /etc/default/prometheus-node-exporter 0644

ssh -o BatchMode=yes -o ConnectTimeout=10 "$TARGET" 'set -euo pipefail
install -d -m 0755 /var/lib/prometheus/node-exporter
chown prometheus:prometheus /var/lib/prometheus/node-exporter
systemctl daemon-reload
systemctl enable --now daisy-backup-status-metrics.timer
systemctl start daisy-backup-status-metrics.service
test "$(systemctl show daisy-backup-status-metrics.service -p Result --value)" = success
metrics=/var/lib/prometheus/node-exporter/daisy_backup_status.prom
test -s "$metrics"
grep -q "^daisy_backup_partial_failure" "$metrics"
grep -q "^daisy_backup_cache_size_bytes" "$metrics"
if grep -Eq "repo=|rclone:|gdrive_capsule" "$metrics"; then
  echo "repository information leaked into metrics" >&2
  exit 1
fi
systemctl status daisy-backup-status-metrics.timer --no-pager
'

echo 'Daisy backup metrics collector deployed and validated.'
