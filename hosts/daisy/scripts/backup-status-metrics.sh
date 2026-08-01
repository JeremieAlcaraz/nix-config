#!/usr/bin/env bash
set -euo pipefail

TEXTFILE_DIR="${TEXTFILE_DIR:-/var/lib/prometheus/node-exporter}"
METRICS_FILE="${METRICS_FILE:-${TEXTFILE_DIR}/daisy_backup_status.prom}"
LOG_FILE="${LOG_FILE:-/var/log/daisy-backup-status-metrics.log}"
BACKUP_INVENTORY_FILE="${BACKUP_INVENTORY_FILE:-/etc/daisy/backup-inventory.tsv}"

# Format: app|ctid|ct_host|timer|service|repo|expected_state.
# Repository is used only inside the CT when needed and is never exported as a label.
[[ -s "$BACKUP_INVENTORY_FILE" ]] || { echo "Missing Daisy backup inventory: $BACKUP_INVENTORY_FILE" >&2; exit 1; }
BACKUPS="$(cat "$BACKUP_INVENTORY_FILE")"

log() {
  printf '%s %s\n' "$(date -Is)" "$*" >>"$LOG_FILE"
}

label_escape() {
  printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'
}

lxc_systemctl_quiet() {
  local ctid="$1"
  shift
  timeout 10 lxc-attach -n "$ctid" -- systemctl "$@" >/dev/null 2>&1
}

lxc_systemctl_value() {
  local ctid="$1"
  shift
  timeout 10 lxc-attach -n "$ctid" -- systemctl "$@" 2>/dev/null || true
}

# Emit one tab-separated row describing the shared Restic runtime contract.
# This reads only CT-local files and never contacts a Restic repository.
lxc_contract_snapshot() {
  local ctid="$1" app="$2" service="$3"
  timeout 20 lxc-attach -n "$ctid" -- env APP="$app" SERVICE="$service" bash -s <<'REMOTE'
set -euo pipefail
state_dir="/var/lib/${APP}-restic-backup"
status_file="${state_dir}/status.json"
progress_file="${state_dir}/progress.json"
locks_file="${state_dir}/locks.json"
cache_dir=/root/.cache/restic
now="$(date +%s)"

file_mode() { [[ -e "$1" ]] && stat -c %a "$1" || echo 0; }
file_owner() { [[ -e "$1" ]] && stat -c %U:%G "$1" || echo missing; }
file_mtime() { [[ -e "$1" ]] && stat -c %Y "$1" || echo 0; }
json_value() {
  local file="$1" filter="$2" fallback="$3"
  if [[ -s "$file" ]] && command -v jq >/dev/null 2>&1; then
    jq -r "$filter // $fallback" "$file" 2>/dev/null || printf '%s\n' "$fallback"
  else
    printf '%s\n' "$fallback"
  fi
}

restart_prevent="$(systemctl show "$SERVICE" -p RestartPreventExitStatus --value 2>/dev/null || true)"
shared_contract=0
if [[ -x /opt/daisy-apps/_shared/restic-json-progress.sh && "$restart_prevent" == *4* ]]; then
  shared_contract=1
fi

status_present=0; status_mtime=0; outcome=unknown; snapshot_success=0; prune_success=0; partial_failure=0; duration=0; processed_bytes=0
progress_present=0; progress_mtime=0; progress_percent=0; phase=unknown
lock_present=0; lock_count=0; oldest_lock_age=0
cache_present=0; cache_mode_compliant=0; cache_owner_compliant=0; cache_size=0
artifact_check_success=1

if [[ -d "$cache_dir" ]]; then
  cache_present=1
  [[ "$(file_mode "$cache_dir")" == 700 ]] && cache_mode_compliant=1
  [[ "$(file_owner "$cache_dir")" == root:root ]] && cache_owner_compliant=1
  cache_size="$(du -s -B1 "$cache_dir" 2>/dev/null | awk 'NR == 1 {print $1+0}')"
fi

if [[ "$shared_contract" == 1 ]]; then
  if [[ -s "$status_file" ]] && jq -e 'type == "object"' "$status_file" >/dev/null 2>&1; then
    status_present=1
    status_mtime="$(file_mtime "$status_file")"
    outcome="$(json_value "$status_file" '.state' '"unknown"')"
    duration="$(json_value "$status_file" '.total_duration' '0')"
    processed_bytes="$(json_value "$status_file" '.total_bytes_processed' '0')"
    case "$outcome" in
      completed) snapshot_success=1; prune_success=1 ;;
      snapshot_succeeded_prune_failed) snapshot_success=1; partial_failure=1 ;;
      failed) ;;
      *) outcome=unknown ;;
    esac
    [[ "$(json_value "$status_file" '.prune_state' '"unknown"')" == completed ]] && prune_success=1
  fi

  if [[ -s "$progress_file" ]] && jq -e 'type == "object"' "$progress_file" >/dev/null 2>&1; then
    progress_present=1
    progress_mtime="$(file_mtime "$progress_file")"
    progress_percent="$(json_value "$progress_file" '.percent_done' '0')"
    phase="$(json_value "$progress_file" '.phase' '"unknown"')"
    case "$phase" in starting|scanning|backing_up|pruning|completed) ;; *) phase=unknown ;; esac
  fi

  if [[ -s "$locks_file" ]] && jq -e 'type == "object"' "$locks_file" >/dev/null 2>&1; then
    lock_present=1
    lock_count="$(json_value "$locks_file" '.lock_count' '0')"
    while IFS= read -r created_at; do
      [[ -n "$created_at" ]] || continue
      lock_epoch="$(date -d "$created_at" +%s 2>/dev/null || echo 0)"
      if (( lock_epoch > 0 && now >= lock_epoch )); then
        age=$((now - lock_epoch))
        (( age <= oldest_lock_age )) || oldest_lock_age="$age"
      fi
    done < <(jq -r '.locks[]?.created_at // empty' "$locks_file")
  fi
else
  # Custom implementations keep existing timer/service metrics but do not
  # participate in the shared artifact contract.
  outcome=unknown
fi

for number in "$status_mtime" "$duration" "$processed_bytes" "$progress_mtime" "$progress_percent" "$lock_count" "$oldest_lock_age" "$cache_size"; do
  [[ "$number" =~ ^[0-9]+([.][0-9]+)?$ ]] || artifact_check_success=0
done

printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
  "$shared_contract" "$artifact_check_success" "$status_present" "$status_mtime" "$outcome" "$snapshot_success" "$prune_success" "$partial_failure" "$duration" "$processed_bytes" \
  "$progress_present" "$progress_mtime" "$progress_percent" "$phase" "$lock_present" "$lock_count" "$oldest_lock_age" \
  "$cache_present" "$cache_mode_compliant" "$cache_owner_compliant" "$cache_size"
REMOTE
}

mkdir -p "$TEXTFILE_DIR" "$(dirname "$LOG_FILE")"
tmp="$(mktemp "${METRICS_FILE}.tmp.XXXXXX")"
trap 'rm -f "$tmp"' EXIT

{
  cat <<'HELP'
# HELP daisy_backup_timer_active Whether the Daisy app backup timer is active inside its LXC container.
# TYPE daisy_backup_timer_active gauge
# HELP daisy_backup_service_failed Whether the Daisy app backup service is in failed state inside its LXC container.
# TYPE daisy_backup_service_failed gauge
# HELP daisy_backup_timer_last_trigger_seconds Unix timestamp of the Daisy app backup timer LastTriggerUSec, or 0 if unknown.
# TYPE daisy_backup_timer_last_trigger_seconds gauge
# HELP daisy_backup_check_success Whether the Daisy host collector could inspect the backup units in the LXC container.
# TYPE daisy_backup_check_success gauge
# HELP daisy_backup_paused Whether the Daisy app backup is intentionally paused.
# TYPE daisy_backup_paused gauge
# HELP daisy_backup_expected_active Whether the Daisy app backup timer is expected to be active.
# TYPE daisy_backup_expected_active gauge
# HELP daisy_backup_shared_contract Whether the workload uses the shared Daisy Restic artifact contract.
# TYPE daisy_backup_shared_contract gauge
# HELP daisy_backup_artifact_check_success Whether shared status/cache artifacts were parsed successfully.
# TYPE daisy_backup_artifact_check_success gauge
# HELP daisy_backup_status_artifact_present Whether the final status artifact exists and is valid JSON.
# TYPE daisy_backup_status_artifact_present gauge
# HELP daisy_backup_status_artifact_mtime_seconds Unix mtime of the final status artifact.
# TYPE daisy_backup_status_artifact_mtime_seconds gauge
# HELP daisy_backup_outcome Current retained backup outcome, exposed as one bounded enum label.
# TYPE daisy_backup_outcome gauge
# HELP daisy_backup_snapshot_success Whether the retained outcome contains a successful snapshot.
# TYPE daisy_backup_snapshot_success gauge
# HELP daisy_backup_prune_success Whether retention/prune completed successfully.
# TYPE daisy_backup_prune_success gauge
# HELP daisy_backup_partial_failure Whether snapshot succeeded but prune failed.
# TYPE daisy_backup_partial_failure gauge
# HELP daisy_backup_last_duration_seconds Duration of the last successful snapshot phase.
# TYPE daisy_backup_last_duration_seconds gauge
# HELP daisy_backup_last_processed_bytes Bytes processed by the last snapshot phase.
# TYPE daisy_backup_last_processed_bytes gauge
# HELP daisy_backup_running Whether the backup service is currently active or activating.
# TYPE daisy_backup_running gauge
# HELP daisy_backup_progress_artifact_present Whether the progress artifact exists and is valid JSON.
# TYPE daisy_backup_progress_artifact_present gauge
# HELP daisy_backup_progress_artifact_mtime_seconds Unix mtime of the progress artifact.
# TYPE daisy_backup_progress_artifact_mtime_seconds gauge
# HELP daisy_backup_progress_percent Current Restic completion fraction from 0 to 1 when available.
# TYPE daisy_backup_progress_percent gauge
# HELP daisy_backup_progress_phase Current bounded progress phase.
# TYPE daisy_backup_progress_phase gauge
# HELP daisy_backup_lock_artifact_present Whether retained lock diagnostics exist.
# TYPE daisy_backup_lock_artifact_present gauge
# HELP daisy_backup_repository_lock_count Number of locks in the retained diagnostic.
# TYPE daisy_backup_repository_lock_count gauge
# HELP daisy_backup_oldest_lock_age_seconds Age of the oldest retained repository lock.
# TYPE daisy_backup_oldest_lock_age_seconds gauge
# HELP daisy_backup_cache_present Whether the persistent Restic cache directory exists.
# TYPE daisy_backup_cache_present gauge
# HELP daisy_backup_cache_mode_compliant Whether the cache mode is 0700.
# TYPE daisy_backup_cache_mode_compliant gauge
# HELP daisy_backup_cache_owner_compliant Whether the cache owner is root:root.
# TYPE daisy_backup_cache_owner_compliant gauge
# HELP daisy_backup_cache_size_bytes Total size of the persistent Restic cache.
# TYPE daisy_backup_cache_size_bytes gauge
# HELP daisy_backup_status_collector_last_run_seconds Unix timestamp of the last Daisy backup status collector run.
# TYPE daisy_backup_status_collector_last_run_seconds gauge
HELP

  while IFS='|' read -r app ctid ct_host timer service _repo expected_state; do
    [[ -n "$app" ]] || continue
    expected_state="${expected_state:-active}"
    labels="app=\"$(label_escape "$app")\",ctid=\"$(label_escape "$ctid")\",ct_host=\"$(label_escape "$ct_host")\",timer=\"$(label_escape "$timer")\",service=\"$(label_escape "$service")\",expected_state=\"$(label_escape "$expected_state")\""

    check_success=1; timer_active=0; service_failed=0; last_trigger_seconds=0; paused=0; expected_active=1; running=0
    shared_contract=0; artifact_check_success=0; status_present=0; status_mtime=0; outcome=unknown; snapshot_success=0; prune_success=0; partial_failure=0; duration=0; processed_bytes=0
    progress_present=0; progress_mtime=0; progress_percent=0; phase=unknown; lock_present=0; lock_count=0; oldest_lock_age=0
    cache_present=0; cache_mode_compliant=0; cache_owner_compliant=0; cache_size=0

    if [[ "$expected_state" == paused ]]; then paused=1; expected_active=0; fi

    if ! timeout 10 lxc-info -n "$ctid" -sH 2>/dev/null | grep -qx RUNNING; then
      if [[ "$expected_state" == paused ]]; then
        log "INFO ctid=$ctid app=$app is intentionally paused"
      else
        check_success=0
        log "WARN ctid=$ctid app=$app is not running or lxc-info failed"
      fi
    else
      lxc_systemctl_quiet "$ctid" is-active --quiet "$timer" && timer_active=1
      service_active="$(lxc_systemctl_value "$ctid" show -p ActiveState --value "$service" | head -n1)"
      case "$service_active" in active|activating|reloading) running=1 ;; esac
      service_result="$(lxc_systemctl_value "$ctid" show -p Result --value "$service" | head -n1)"
      if lxc_systemctl_quiet "$ctid" is-failed --quiet "$service" || [[ -n "$service_result" && "$service_result" != success ]]; then service_failed=1; fi
      last_trigger="$(lxc_systemctl_value "$ctid" show -p LastTriggerUSec --value "$timer" | head -n1)"
      if [[ -n "$last_trigger" && "$last_trigger" != n/a ]]; then
        parsed="$(date -d "$last_trigger" +%s 2>/dev/null || true)"
        [[ -z "$parsed" ]] || last_trigger_seconds="$parsed"
      fi

      if contract_row="$(lxc_contract_snapshot "$ctid" "$app" "$service" 2>/dev/null)"; then
        IFS=$'\t' read -r shared_contract artifact_check_success status_present status_mtime outcome snapshot_success prune_success partial_failure duration processed_bytes \
          progress_present progress_mtime progress_percent phase lock_present lock_count oldest_lock_age \
          cache_present cache_mode_compliant cache_owner_compliant cache_size <<<"$contract_row"
      else
        artifact_check_success=0
        log "WARN ctid=$ctid app=$app shared contract inspection failed"
      fi
    fi

    printf 'daisy_backup_timer_active{%s} %s\n' "$labels" "$timer_active"
    printf 'daisy_backup_service_failed{%s} %s\n' "$labels" "$service_failed"
    printf 'daisy_backup_timer_last_trigger_seconds{%s} %s\n' "$labels" "$last_trigger_seconds"
    printf 'daisy_backup_check_success{%s} %s\n' "$labels" "$check_success"
    printf 'daisy_backup_paused{%s} %s\n' "$labels" "$paused"
    printf 'daisy_backup_expected_active{%s} %s\n' "$labels" "$expected_active"
    printf 'daisy_backup_shared_contract{%s} %s\n' "$labels" "$shared_contract"
    printf 'daisy_backup_artifact_check_success{%s} %s\n' "$labels" "$artifact_check_success"
    printf 'daisy_backup_status_artifact_present{%s} %s\n' "$labels" "$status_present"
    printf 'daisy_backup_status_artifact_mtime_seconds{%s} %s\n' "$labels" "$status_mtime"
    printf 'daisy_backup_outcome{%s,outcome="%s"} 1\n' "$labels" "$(label_escape "$outcome")"
    printf 'daisy_backup_snapshot_success{%s} %s\n' "$labels" "$snapshot_success"
    printf 'daisy_backup_prune_success{%s} %s\n' "$labels" "$prune_success"
    printf 'daisy_backup_partial_failure{%s} %s\n' "$labels" "$partial_failure"
    printf 'daisy_backup_last_duration_seconds{%s} %s\n' "$labels" "$duration"
    printf 'daisy_backup_last_processed_bytes{%s} %s\n' "$labels" "$processed_bytes"
    printf 'daisy_backup_running{%s} %s\n' "$labels" "$running"
    printf 'daisy_backup_progress_artifact_present{%s} %s\n' "$labels" "$progress_present"
    printf 'daisy_backup_progress_artifact_mtime_seconds{%s} %s\n' "$labels" "$progress_mtime"
    printf 'daisy_backup_progress_percent{%s} %s\n' "$labels" "$progress_percent"
    printf 'daisy_backup_progress_phase{%s,phase="%s"} 1\n' "$labels" "$(label_escape "$phase")"
    printf 'daisy_backup_lock_artifact_present{%s} %s\n' "$labels" "$lock_present"
    printf 'daisy_backup_repository_lock_count{%s} %s\n' "$labels" "$lock_count"
    printf 'daisy_backup_oldest_lock_age_seconds{%s} %s\n' "$labels" "$oldest_lock_age"
    printf 'daisy_backup_cache_present{%s} %s\n' "$labels" "$cache_present"
    printf 'daisy_backup_cache_mode_compliant{%s} %s\n' "$labels" "$cache_mode_compliant"
    printf 'daisy_backup_cache_owner_compliant{%s} %s\n' "$labels" "$cache_owner_compliant"
    printf 'daisy_backup_cache_size_bytes{%s} %s\n' "$labels" "$cache_size"
  done <<<"$BACKUPS"

  printf 'daisy_backup_status_collector_last_run_seconds %s\n' "$(date +%s)"
} >"$tmp"

chmod 0644 "$tmp"
mv "$tmp" "$METRICS_FILE"
trap - EXIT
log "wrote $METRICS_FILE"
