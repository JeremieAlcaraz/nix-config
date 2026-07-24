#!/usr/bin/env bash
set -euo pipefail

TEXTFILE_DIR="${TEXTFILE_DIR:-/var/lib/prometheus/node-exporter}"
METRICS_FILE="${METRICS_FILE:-${TEXTFILE_DIR}/crocus_backup_status.prom}"
LOG_FILE="${LOG_FILE:-/var/log/crocus-backup-status-metrics.log}"
BACKUP_INVENTORY_FILE="${BACKUP_INVENTORY_FILE:-/etc/crocus/backup-inventory.tsv}"

# Format: app|ctid|ct_host|timer|service|repo|expected_state.
# The file is generated from first-class host inventories and versioned beside Crocus.
[[ -s "$BACKUP_INVENTORY_FILE" ]] || { echo "Missing Crocus backup inventory: $BACKUP_INVENTORY_FILE" >&2; exit 1; }
BACKUPS="$(cat "$BACKUP_INVENTORY_FILE")"

log() {
  printf '%s %s\n' "$(date -Is)" "$*" >>"${LOG_FILE}"
}

label_escape() {
  printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'
}

lxc_systemctl_quiet() {
  local ctid="$1"
  shift
  timeout 10 pct exec "${ctid}" -- systemctl "$@" >/dev/null 2>&1
}

lxc_systemctl_value() {
  local ctid="$1"
  shift
  timeout 10 pct exec "${ctid}" -- systemctl "$@" 2>/dev/null || true
}

mkdir -p "${TEXTFILE_DIR}" "$(dirname "${LOG_FILE}")"
tmp="$(mktemp "${METRICS_FILE}.tmp.XXXXXX")"
trap 'rm -f "${tmp}"' EXIT

{
  echo '# HELP crocus_backup_timer_active Whether the Crocus workload backup timer is active inside its LXC container.'
  echo '# TYPE crocus_backup_timer_active gauge'
  echo '# HELP crocus_backup_service_failed Whether the Crocus workload backup service is in failed state inside its LXC container.'
  echo '# TYPE crocus_backup_service_failed gauge'
  echo '# HELP crocus_backup_timer_last_trigger_seconds Unix timestamp of the Crocus workload backup timer LastTriggerUSec, or 0 if unknown.'
  echo '# TYPE crocus_backup_timer_last_trigger_seconds gauge'
  echo '# HELP crocus_backup_check_success Whether the Crocus host collector could inspect the backup units in the LXC container.'
  echo '# TYPE crocus_backup_check_success gauge'
  echo '# HELP crocus_backup_paused Whether the Crocus workload backup is intentionally paused.'
  echo '# TYPE crocus_backup_paused gauge'
  echo '# HELP crocus_backup_expected_active Whether the Crocus workload backup timer is expected to be active.'
  echo '# TYPE crocus_backup_expected_active gauge'
  echo '# HELP crocus_backup_status_collector_last_run_seconds Unix timestamp of the last Crocus backup status collector run.'
  echo '# TYPE crocus_backup_status_collector_last_run_seconds gauge'

  while IFS='|' read -r app ctid ct_host timer service repo expected_state; do
    [[ -n "${app}" ]] || continue
    expected_state="${expected_state:-active}"
    labels="app=\"$(label_escape "${app}")\",ctid=\"$(label_escape "${ctid}")\",ct_host=\"$(label_escape "${ct_host}")\",timer=\"$(label_escape "${timer}")\",service=\"$(label_escape "${service}")\",repo=\"$(label_escape "${repo}")\",expected_state=\"$(label_escape "${expected_state}")\""

    check_success=1
    timer_active=0
    service_failed=0
    last_trigger_seconds=0
    paused=0
    expected_active=1

    if [[ "${expected_state}" == "paused" ]]; then
      paused=1
      expected_active=0
    fi

    if ! timeout 10 pct status "${ctid}" 2>/dev/null | grep -qx 'status: running'; then
      if [[ "${expected_state}" == "paused" ]]; then
        log "INFO ctid=${ctid} app=${app} is intentionally paused"
      else
        check_success=0
        log "WARN ctid=${ctid} app=${app} is not running or pct status failed"
      fi
    else
      if lxc_systemctl_quiet "${ctid}" is-active --quiet "${timer}"; then
        timer_active=1
      fi

      service_result="$(lxc_systemctl_value "${ctid}" show -p Result --value "${service}" | head -n1)"
      if lxc_systemctl_quiet "${ctid}" is-failed --quiet "${service}" \
        || [[ -n "${service_result}" && "${service_result}" != "success" ]]; then
        # Restart=on-failure transitions through activating/auto-restart, where
        # is-failed is false even though the latest attempt failed. Keep the
        # backup non-compliant until a retry completes successfully.
        service_failed=1
      fi

      last_trigger="$(lxc_systemctl_value "${ctid}" show -p LastTriggerUSec --value "${timer}" | head -n1)"
      if [[ -n "${last_trigger}" && "${last_trigger}" != "n/a" ]]; then
        if parsed="$(date -d "${last_trigger}" +%s 2>/dev/null)"; then
          last_trigger_seconds="${parsed}"
        fi
      fi
    fi

    printf 'crocus_backup_timer_active{%s} %s\n' "${labels}" "${timer_active}"
    printf 'crocus_backup_service_failed{%s} %s\n' "${labels}" "${service_failed}"
    printf 'crocus_backup_timer_last_trigger_seconds{%s} %s\n' "${labels}" "${last_trigger_seconds}"
    printf 'crocus_backup_check_success{%s} %s\n' "${labels}" "${check_success}"
    printf 'crocus_backup_paused{%s} %s\n' "${labels}" "${paused}"
    printf 'crocus_backup_expected_active{%s} %s\n' "${labels}" "${expected_active}"
  done <<<"${BACKUPS}"

  printf 'crocus_backup_status_collector_last_run_seconds %s\n' "$(date +%s)"
} >"${tmp}"

chmod 0644 "${tmp}"
mv "${tmp}" "${METRICS_FILE}"
trap - EXIT
log "wrote ${METRICS_FILE}"
