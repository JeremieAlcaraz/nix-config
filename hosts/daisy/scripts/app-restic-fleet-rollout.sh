#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF' >&2
Usage:
  app-restic-fleet-rollout.sh plan
  app-restic-fleet-rollout.sh audit [host]
  app-restic-fleet-rollout.sh apply <host> <workload> <confirmation>

The apply mode accepts exactly one inventory-derived shared workload. There is
intentionally no all/parallel apply mode. Required confirmation:
  ROLL-OUT-RESTIC-<host>-<workload>
EOF
}

MODE="${1:-plan}"
shift || true
ROOT="${INFRA_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
INDEX="${RESTIC_FLEET_INDEX_HELPER:-$ROOT/scripts/inventory/derive-daisy-guest-index.py}"
SETUP="${RESTIC_FLEET_SETUP_HELPER:-$ROOT/ops/proxmox/lxc-app-host/restic-setup.sh}"
if [[ -n "${RESTIC_FLEET_REMOTE_SHELL:-}" ]]; then
  REMOTE=("$RESTIC_FLEET_REMOTE_SHELL")
else
  REMOTE=(tailscale ssh)
fi

[[ -x "$INDEX" || -f "$INDEX" ]] || { echo "missing Daisy index helper: $INDEX" >&2; exit 1; }
[[ -x "$SETUP" ]] || { echo "missing Restic setup helper: $SETUP" >&2; exit 1; }

rows="$(python3 "$INDEX" --root "$ROOT" --format backup-tsv)"

resolve_config() {
  local host="$1" workload="$2"
  printf '%s/hosts/%s/services/%s/backup/config.yaml' "$ROOT" "$host" "$workload"
}

classify() {
  local host="$1" workload="$2" expected_state="$3"
  local config backup_dir
  if [[ "$expected_state" == paused ]]; then
    echo paused
    return
  fi
  config="$(resolve_config "$host" "$workload")"
  if [[ ! -f "$config" ]]; then
    echo custom
    return
  fi
  backup_dir="$(dirname "$config")"
  if [[ -f "$backup_dir/restic-backup.sh" ]] || find "$backup_dir/systemd" -maxdepth 1 -type f -name '*restic-backup.service' -print -quit 2>/dev/null | grep -q .; then
    echo custom
    return
  fi
  if [[ "$(yq -r '.repository // ""' "$config")" != "rclone:gdrive_capsule:$workload" ]]; then
    echo custom
    return
  fi
  echo shared
}

find_row() {
  local wanted_host="$1" wanted_workload="$2"
  awk -F'|' -v host="$wanted_host" -v workload="$wanted_workload" '$1 == workload && $3 == host {print; found=1} END {if (!found) exit 1}' <<<"$rows"
}

remote_preflight() {
  local host="$1" repo="$2" service="$3"
  "${REMOTE[@]}" "root@$host" \
    "REPO=$(printf '%q' "$repo") SERVICE=$(printf '%q' "$service") bash -s" <<'REMOTE'
set -euo pipefail
active="$(systemctl show "$SERVICE" -p ActiveState --value 2>/dev/null || echo unknown)"
case "$active" in active|activating|reloading) echo "active_state=$active"; exit 20 ;; esac
if pgrep -x restic >/dev/null 2>&1 || pgrep -x rclone >/dev/null 2>&1; then echo 'backup_process_running=true'; exit 21; fi
if pgrep -x apt >/dev/null 2>&1 || pgrep -x apt-get >/dev/null 2>&1 || pgrep -x dpkg >/dev/null 2>&1; then echo 'package_process_running=true'; exit 24; fi
locks="$(RESTIC_PASSWORD_FILE=/root/.config/restic/password RESTIC_CACHE_DIR=/root/.cache/restic restic list locks --no-lock --repo "$REPO" 2>/dev/null)" || { echo 'lock_diagnosis=failed'; exit 22; }
[[ -z "$locks" ]] || { echo 'repository_locks_present=true'; exit 23; }
echo 'preflight=clean'
REMOTE
}

print_plan() {
  printf 'HOST\tWORKLOAD\tSTATE\tCLASSIFICATION\tCONFIRMATION\n'
  while IFS='|' read -r workload _ctid host _timer _service _repo expected_state; do
    [[ -n "$workload" ]] || continue
    classification="$(classify "$host" "$workload" "$expected_state")"
    confirmation='-'
    [[ "$classification" != shared ]] || confirmation="ROLL-OUT-RESTIC-${host}-${workload}"
    printf '%s\t%s\t%s\t%s\t%s\n' "$host" "$workload" "$expected_state" "$classification" "$confirmation"
  done <<<"$rows"
}

remote_audit() {
  local host="$1" workload="$2" repo="$3" service="$4" timer="$5"
  local expected_backup expected_parser expected_trigger expected_locks
  expected_backup="$(sha256sum "$ROOT/hosts/daisy/scripts/app-restic-backup.sh" | awk '{print $1}')"
  expected_parser="$(sha256sum "$ROOT/hosts/daisy/scripts/app-restic-json-progress.sh" | awk '{print $1}')"
  expected_trigger="$(sha256sum "$ROOT/hosts/daisy/scripts/app-restic-trigger-remote.sh" | awk '{print $1}')"
  expected_locks="$(sha256sum "$ROOT/hosts/daisy/scripts/app-restic-lock-diagnostics.sh" | awk '{print $1}')"

  "${REMOTE[@]}" "root@$host" \
    "APP=$(printf '%q' "$workload") REPO=$(printf '%q' "$repo") SERVICE=$(printf '%q' "$service") TIMER=$(printf '%q' "$timer") EXPECTED_BACKUP='$expected_backup' EXPECTED_PARSER='$expected_parser' EXPECTED_TRIGGER='$expected_trigger' EXPECTED_LOCKS='$expected_locks' bash -s" <<'REMOTE'
set -euo pipefail
shared=/opt/daisy-apps/_shared
state_dir="/var/lib/${APP}-restic-backup"
value() { systemctl show "$1" -p "$2" --value 2>/dev/null || true; }
checksum() { [[ -f "$1" ]] && sha256sum "$1" | awk '{print $1}' || echo missing; }
mode() { [[ -e "$1" ]] && stat -c %a "$1" || echo missing; }
owner() { [[ -e "$1" ]] && stat -c %U:%G "$1" || echo missing; }
process_count="$( (pgrep -x restic || true; pgrep -x rclone || true) | sort -u | awk 'NF' | wc -l | tr -d ' ')"
package_process_count="$( (pgrep -x apt || true; pgrep -x apt-get || true; pgrep -x dpkg || true) | sort -u | awk 'NF' | wc -l | tr -d ' ')"
lock_count=unknown
if [[ -s /root/.config/restic/password ]]; then
  if locks="$(RESTIC_PASSWORD_FILE=/root/.config/restic/password RESTIC_CACHE_DIR=/root/.cache/restic restic list locks --no-lock --repo "$REPO" 2>/dev/null)"; then
    lock_count="$(awk 'NF {count++} END {print count+0}' <<<"$locks")"
  fi
fi
printf 'host=%s\n' "$(hostname -s)"
printf 'workload=%s\n' "$APP"
printf 'service_active_state=%s\n' "$(value "$SERVICE" ActiveState)"
printf 'service_result=%s\n' "$(value "$SERVICE" Result)"
printf 'restart_prevent_exit_status=%s\n' "$(value "$SERVICE" RestartPreventExitStatus)"
printf 'exec_start_pre=%s\n' "$(value "$SERVICE" ExecStartPre)"
printf 'service_fragment_path=%s\n' "$(value "$SERVICE" FragmentPath)"
printf 'service_dropin_paths=%s\n' "$(value "$SERVICE" DropInPaths)"
printf 'timer_active_state=%s\n' "$(value "$TIMER" ActiveState)"
printf 'timer_unit_state=%s\n' "$(value "$TIMER" UnitFileState)"
printf 'backup_process_count=%s\n' "$process_count"
printf 'package_process_count=%s\n' "$package_process_count"
printf 'lock_count=%s\n' "$lock_count"
printf 'cache_mode=%s\n' "$(mode /root/.cache/restic)"
printf 'cache_owner=%s\n' "$(owner /root/.cache/restic)"
printf 'progress_mode=%s\n' "$(mode "$state_dir/progress.json")"
printf 'status_mode=%s\n' "$(mode "$state_dir/status.json")"
printf 'backup_helper_converged=%s\n' "$([[ "$(checksum "$shared/restic-backup.sh")" == "$EXPECTED_BACKUP" ]] && echo true || echo false)"
printf 'parser_helper_converged=%s\n' "$([[ "$(checksum "$shared/restic-json-progress.sh")" == "$EXPECTED_PARSER" ]] && echo true || echo false)"
printf 'trigger_helper_converged=%s\n' "$([[ "$(checksum "$shared/restic-trigger.sh")" == "$EXPECTED_TRIGGER" ]] && echo true || echo false)"
printf 'lock_helper_converged=%s\n' "$([[ "$(checksum "$shared/restic-lock-diagnostics.sh")" == "$EXPECTED_LOCKS" ]] && echo true || echo false)"
REMOTE
}

case "$MODE" in
  plan)
    [[ $# -eq 0 ]] || { usage; exit 2; }
    print_plan
    ;;
  audit)
    [[ $# -le 1 ]] || { usage; exit 2; }
    host_filter="${1:-}"
    matched=0
    while IFS='|' read -r workload _ctid host timer service repo expected_state; do
      [[ -n "$workload" ]] || continue
      [[ -z "$host_filter" || "$host" == "$host_filter" ]] || continue
      classification="$(classify "$host" "$workload" "$expected_state")"
      printf '=== %s/%s classification=%s state=%s ===\n' "$host" "$workload" "$classification" "$expected_state"
      if [[ "$classification" == shared ]]; then
        remote_audit "$host" "$workload" "$repo" "$service" "$timer"
      else
        echo 'audit=skipped'
      fi
      matched=$((matched + 1))
    done <<<"$rows"
    (( matched > 0 )) || { echo "no Daisy backup target matched: ${host_filter:-all}" >&2; exit 1; }
    ;;
  apply)
    [[ $# -eq 3 ]] || { usage; exit 2; }
    host="$1" workload="$2" confirmation="$3"
    [[ "$host" != all && "$workload" != all ]] || { echo 'all/parallel apply is forbidden' >&2; exit 2; }
    row="$(find_row "$host" "$workload")" || { echo "unknown inventory target: $host/$workload" >&2; exit 1; }
    IFS='|' read -r _workload _ctid _host timer service repo expected_state <<<"$row"
    classification="$(classify "$host" "$workload" "$expected_state")"
    [[ "$classification" == shared ]] || { echo "apply refused: $host/$workload classification=$classification" >&2; exit 1; }
    required="ROLL-OUT-RESTIC-${host}-${workload}"
    [[ "$confirmation" == "$required" ]] || { echo "apply requires exact confirmation: $required" >&2; exit 2; }

    if preflight="$(remote_preflight "$host" "$repo" "$service")"; then
      printf '%s\n' "$preflight"
    else
      rc=$?
      printf '%s\n' "$preflight" >&2
      echo "apply preflight failed for $host/$workload (rc=$rc)" >&2
      exit "$rc"
    fi
    "$SETUP" --host "$host" --workload "$workload" apply
    remote_audit "$host" "$workload" "$repo" "$service" "$timer"
    ;;
  *)
    usage
    exit 2
    ;;
esac
