#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
MODE="${1:-dry-run}"

case "${MODE}" in
  dry-run|apply) ;;
  *) echo "Usage: $0 [dry-run|apply]" >&2; exit 2 ;;
esac

run() {
  local label="$1"
  shift
  if [[ "${MODE}" == "dry-run" ]]; then
    printf '[DRY-RUN] %s:' "${label}"
    printf ' %q' "$@"
    printf '\n'
  else
    "$@"
  fi
}

SCRIPT_SRC="${ROOT}/hosts/daisy/scripts/backup-status-metrics.sh"
SERVICE_SRC="${ROOT}/hosts/daisy/systemd/daisy-backup-status-metrics.service"
TIMER_SRC="${ROOT}/hosts/daisy/systemd/daisy-backup-status-metrics.timer"
NODE_EXPORTER_DEFAULT_SRC="${ROOT}/hosts/daisy/config/prometheus-node-exporter.default"
BACKUP_INVENTORY_SRC="${ROOT}/hosts/daisy/generated/backup-inventory.tsv"
[[ -s "$BACKUP_INVENTORY_SRC" ]] || { echo "Derived Daisy backup inventory is empty; regenerate it from the first-class inventories" >&2; exit 1; }

for path in "${SCRIPT_SRC}" "${SERVICE_SRC}" "${TIMER_SRC}" "${NODE_EXPORTER_DEFAULT_SRC}"; do
  [[ -f "${path}" ]] || { echo "Missing ${path}" >&2; exit 1; }
done

run mkdir mkdir -p /etc/daisy
run install install -m 0644 "$BACKUP_INVENTORY_SRC" /etc/daisy/backup-inventory.tsv
run install install -m 0755 "${SCRIPT_SRC}" /usr/local/sbin/daisy-backup-status-metrics
run install install -m 0644 "${SERVICE_SRC}" /etc/systemd/system/daisy-backup-status-metrics.service
run install install -m 0644 "${TIMER_SRC}" /etc/systemd/system/daisy-backup-status-metrics.timer
run install install -m 0644 "${NODE_EXPORTER_DEFAULT_SRC}" /etc/default/prometheus-node-exporter
run mkdir mkdir -p /var/lib/prometheus/node-exporter
run chown chown prometheus:prometheus /var/lib/prometheus/node-exporter
run systemctl systemctl daemon-reload
run systemctl systemctl restart prometheus-node-exporter
run systemctl systemctl enable --now daisy-backup-status-metrics.timer
run systemctl systemctl start daisy-backup-status-metrics.service

if [[ "${MODE}" == "apply" ]]; then
  systemctl status daisy-backup-status-metrics.timer --no-pager
  test -s /var/lib/prometheus/node-exporter/daisy_backup_status.prom
  grep -E '^(daisy_backup_timer_active|daisy_backup_service_failed|daisy_backup_partial_failure|daisy_backup_repository_lock_count|daisy_backup_cache_size_bytes|daisy_backup_check_success)' /var/lib/prometheus/node-exporter/daisy_backup_status.prom | head -30
fi
