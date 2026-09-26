#!/usr/bin/env bash
set -euo pipefail

CTID="${ANEMONE_CTID:-132}"
TEXTFILE_DIR="${TEXTFILE_DIR:-/var/lib/prometheus/node-exporter}"
METRICS_FILE="${METRICS_FILE:-${TEXTFILE_DIR}/anemone_health.prom}"
LOG_FILE="${LOG_FILE:-/var/log/anemone-health-metrics.log}"

log() {
  printf '%s %s\n' "$(date -Is)" "$*" >>"$LOG_FILE"
}

mkdir -p "$TEXTFILE_DIR" "$(dirname "$LOG_FILE")"
tmp="$(mktemp "${METRICS_FILE}.tmp.XXXXXX")"
trap 'rm -f "$tmp"' EXIT

last_restart_count() {
  if [[ -r "$METRICS_FILE" ]]; then
    awk '
      $1 ~ /^anemone_pi_telegram_restarts_total\{/ && $2 ~ /^[0-9]+$/ { value = $2 }
      END { if (value != "") print value }
    ' "$METRICS_FILE"
  fi
}

collector_success=0
pid1_rss_bytes=0
telegram_active=0
telegram_restarts="$(last_restart_count)"
telegram_restarts="${telegram_restarts:-0}"
telegram_memory_bytes=0
telegram_memory_peak_bytes=0

if timeout 10 pct status "$CTID" 2>/dev/null | grep -q 'status: running'; then
  if snapshot="$(timeout 15 pct exec "$CTID" -- bash -s <<'REMOTE'
set -euo pipefail
service=pi-telegram-channel.service
rss_kib="$(awk '$1 == "VmRSS:" { print $2 }' /proc/1/status)"
active_state="$(systemctl show "$service" -p ActiveState --value)"
restarts="$(systemctl show "$service" -p NRestarts --value)"
memory_current="$(systemctl show "$service" -p MemoryCurrent --value)"
memory_peak="$(systemctl show "$service" -p MemoryPeak --value)"
[[ "$rss_kib" =~ ^[0-9]+$ ]]
[[ "$restarts" =~ ^[0-9]+$ ]]
metric_or_zero() {
  local value="$1"
  if [[ "$value" =~ ^[0-9]+$ && "$value" != 18446744073709551615 ]]; then
    printf '%s' "$value"
  else
    printf '0'
  fi
}
[[ "$active_state" == active ]] && active=1 || active=0
printf '%s\t%s\t%s\t%s\t%s\n' \
  "$rss_kib" "$active" "$restarts" "$(metric_or_zero "$memory_current")" "$(metric_or_zero "$memory_peak")"
REMOTE
)"; then
    IFS=$'\t' read -r pid1_rss_kib telegram_active telegram_restarts telegram_memory_bytes telegram_memory_peak_bytes <<<"$snapshot"
    if [[ "$pid1_rss_kib" =~ ^[0-9]+$ && "$telegram_active" =~ ^[01]$ && "$telegram_restarts" =~ ^[0-9]+$ && "$telegram_memory_bytes" =~ ^[0-9]+$ && "$telegram_memory_peak_bytes" =~ ^[0-9]+$ ]]; then
      pid1_rss_bytes=$((pid1_rss_kib * 1024))
      collector_success=1
    else
      log "WARN ctid=$CTID returned an invalid health snapshot"
    fi
  else
    log "WARN ctid=$CTID health inspection failed"
  fi
else
  log "WARN ctid=$CTID is not running or pct status failed"
fi

cat >"$tmp" <<EOF
# HELP anemone_systemd_pid1_resident_bytes Resident memory used by systemd PID 1 inside Anemone.
# TYPE anemone_systemd_pid1_resident_bytes gauge
anemone_systemd_pid1_resident_bytes{ctid="$CTID",guest="anemone"} $pid1_rss_bytes
# HELP anemone_pi_telegram_active Whether pi-telegram-channel.service is active.
# TYPE anemone_pi_telegram_active gauge
anemone_pi_telegram_active{ctid="$CTID",guest="anemone",service="pi-telegram-channel.service"} $telegram_active
# HELP anemone_pi_telegram_restarts_total Automatic restarts reported by systemd for pi-telegram-channel.service.
# TYPE anemone_pi_telegram_restarts_total counter
anemone_pi_telegram_restarts_total{ctid="$CTID",guest="anemone",service="pi-telegram-channel.service"} $telegram_restarts
# HELP anemone_pi_telegram_memory_bytes Current cgroup memory used by pi-telegram-channel.service.
# TYPE anemone_pi_telegram_memory_bytes gauge
anemone_pi_telegram_memory_bytes{ctid="$CTID",guest="anemone",service="pi-telegram-channel.service"} $telegram_memory_bytes
# HELP anemone_pi_telegram_memory_peak_bytes Peak cgroup memory used by pi-telegram-channel.service.
# TYPE anemone_pi_telegram_memory_peak_bytes gauge
anemone_pi_telegram_memory_peak_bytes{ctid="$CTID",guest="anemone",service="pi-telegram-channel.service"} $telegram_memory_peak_bytes
# HELP anemone_health_check_success Whether Daisy could inspect PID 1 and Telegram service health inside Anemone.
# TYPE anemone_health_check_success gauge
anemone_health_check_success{ctid="$CTID",guest="anemone"} $collector_success
# HELP anemone_health_collector_last_run_seconds Unix timestamp of the last collector run.
# TYPE anemone_health_collector_last_run_seconds gauge
anemone_health_collector_last_run_seconds{ctid="$CTID",guest="anemone"} $(date +%s)
EOF

chmod 0644 "$tmp"
mv "$tmp" "$METRICS_FILE"
trap - EXIT
log "wrote $METRICS_FILE success=$collector_success"
