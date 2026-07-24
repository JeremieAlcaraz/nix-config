#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
MODE="${1:-dry-run}"

case "${MODE}" in
  dry-run|apply) ;;
  *) echo "Usage: $0 [dry-run|apply]" >&2; exit 2 ;;
esac

SCRIPT_SRC="${ROOT}/hosts/crocus/scripts/backup-status-metrics.sh"
SERVICE_SRC="${ROOT}/hosts/crocus/systemd/crocus-backup-status-metrics.service"
TIMER_SRC="${ROOT}/hosts/crocus/systemd/crocus-backup-status-metrics.timer"
NODE_EXPORTER_UNIT_SRC="${ROOT}/hosts/crocus/config/node-exporter.service"
BACKUP_INVENTORY_SRC="${ROOT}/hosts/crocus/generated/backup-inventory.tsv"
[[ -s "$BACKUP_INVENTORY_SRC" ]] || { echo "Derived Crocus backup inventory is empty; regenerate it from the first-class inventories" >&2; exit 1; }

for path in "${SCRIPT_SRC}" "${SERVICE_SRC}" "${TIMER_SRC}" "${NODE_EXPORTER_UNIT_SRC}"; do
  [[ -f "${path}" ]] || { echo "Missing ${path}" >&2; exit 1; }
done

if [[ "${MODE}" == "dry-run" ]]; then
  cat <<'EOF'
Crocus backup status metrics plan
  target:      root@crocus (Proxmox node)
  collector:   /usr/local/sbin/crocus-backup-status-metrics
  inventory:   /etc/crocus/backup-inventory.tsv (6 workloads: calendula, clover, bellflower, fuchsia, larkspur, carnation)
  textfile:    /var/lib/prometheus/node-exporter/crocus_backup_status.prom
  node unit:   /etc/systemd/system/node-exporter.service gains --collector.textfile.directory
  cadence:     every 5 minutes + 30s jitter
  containers:  read-only pct status/exec systemctl queries; no workload mutation
DRY RUN: no SSH connection, unit change or metrics write was performed.
EOF
  exit 0
fi

install_remote() {
  local source="$1" destination="$2" mode="$3"
  # shellcheck disable=SC2029 # The destination/mode expansion is intentional client-side templating.
  ssh crocus \
    "set -euo pipefail; tmp=\$(mktemp '${destination}.XXXXXX'); trap 'rm -f \"\$tmp\"' EXIT; cat >\"\$tmp\"; chmod '$mode' \"\$tmp\"; mv -f \"\$tmp\" '$destination'; trap - EXIT" \
    <"$source"
}

ssh crocus 'mkdir -p /etc/crocus /var/lib/prometheus/node-exporter'
install_remote "$BACKUP_INVENTORY_SRC" /etc/crocus/backup-inventory.tsv 0644
install_remote "$SCRIPT_SRC" /usr/local/sbin/crocus-backup-status-metrics 0755
install_remote "$SERVICE_SRC" /etc/systemd/system/crocus-backup-status-metrics.service 0644
install_remote "$TIMER_SRC" /etc/systemd/system/crocus-backup-status-metrics.timer 0644
install_remote "$NODE_EXPORTER_UNIT_SRC" /etc/systemd/system/node-exporter.service 0644

ssh crocus 'set -euo pipefail
systemctl daemon-reload
systemctl restart node-exporter
systemctl enable --now crocus-backup-status-metrics.timer
systemctl start crocus-backup-status-metrics.service
systemctl is-active --quiet node-exporter
systemctl is-active --quiet crocus-backup-status-metrics.timer
test -s /var/lib/prometheus/node-exporter/crocus_backup_status.prom
grep -c "^crocus_backup_timer_active" /var/lib/prometheus/node-exporter/crocus_backup_status.prom
curl -fsS http://127.0.0.1:9100/metrics | grep -c "^crocus_backup_timer_active" '

echo "Crocus backup status metrics converged: collector active and metrics exposed by Node Exporter."
