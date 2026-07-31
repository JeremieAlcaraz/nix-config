#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF' >&2
Usage: app-restic-lock-diagnostics.sh <app> <repo> [diagnose|unlock] [lock-id] [confirmation]

Diagnose is read-only. Unlock is guarded and requires the exact set of local
stale locks after proving that no restic or rclone process is running. The
read-only report provides the required lock set and confirmation token.
EOF
}

APP="${1:-}"
REPO="${2:-}"
MODE="${3:-diagnose}"
REQUESTED_LOCK_ID="${4:-}"
CONFIRMATION="${5:-}"
RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE:-/root/.config/restic/password}"
RESTIC_CACHE_DIR="${RESTIC_CACHE_DIR:-/root/.cache/restic}"
STALE_LOCK_MIN_AGE_SECONDS="${STALE_LOCK_MIN_AGE_SECONDS:-3600}"

[[ "$APP" =~ ^[a-z][a-z0-9-]*$ ]] || { usage; exit 2; }
[[ -n "$REPO" ]] || { usage; exit 2; }
case "$MODE" in diagnose|unlock) ;; *) usage; exit 2 ;; esac
[[ "$STALE_LOCK_MIN_AGE_SECONDS" =~ ^[0-9]+$ ]] || { echo 'STALE_LOCK_MIN_AGE_SECONDS must be a non-negative integer' >&2; exit 2; }
[[ -s "$RESTIC_PASSWORD_FILE" ]] || { echo 'Restic password file is missing' >&2; exit 1; }

export RESTIC_PASSWORD_FILE RESTIC_CACHE_DIR
local_hostname="$(hostname -s)"
now_epoch="$(date +%s)"
locks_json='[]'
lock_ids=()
if ! lock_list="$(restic list locks --no-lock --repo "$REPO" 2>/dev/null)"; then
  echo 'Unable to list Restic locks; repository details suppressed' >&2
  exit 1
fi

while IFS= read -r lock_id; do
  [[ -n "$lock_id" ]] || continue
  lock_ids+=("$lock_id")
  if ! lock="$(restic cat lock "$lock_id" --no-lock --repo "$REPO" 2>/dev/null)" || ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"$lock"; then
    locks_json="$(jq -c --arg id "$lock_id" '. + [{id:$id,classification:"unreadable",remediation_allowed:false}]' <<<"$locks_json")"
    continue
  fi

  owner_host="$(jq -r '.hostname // "unknown"' <<<"$lock")"
  username="$(jq -r '.username // "unknown"' <<<"$lock")"
  pid="$(jq -r '.pid // 0' <<<"$lock")"
  created_at="$(jq -r '.time // ""' <<<"$lock")"
  exclusive="$(jq -r '.exclusive // false' <<<"$lock")"
  lock_epoch=0
  [[ -z "$created_at" ]] || lock_epoch="$(date -d "$created_at" +%s 2>/dev/null || echo 0)"
  age_seconds=0
  (( lock_epoch <= 0 || now_epoch < lock_epoch )) || age_seconds=$((now_epoch - lock_epoch))

  matching_process_running=false
  classification=remote_owner_unverifiable
  remediation_allowed=false
  if [[ "$owner_host" == "$local_hostname" ]]; then
    classification=local_recent_or_unknown
    process_name="$(ps -p "$pid" -o comm= 2>/dev/null | awk 'NR == 1 {gsub(/^ +| +$/, ""); print}' || true)"
    case "$process_name" in
      restic|rclone) matching_process_running=true ;;
    esac
    if [[ "$matching_process_running" == true ]]; then
      classification=active_local_process
    elif (( lock_epoch > 0 && age_seconds >= STALE_LOCK_MIN_AGE_SECONDS )); then
      classification=stale_candidate
      remediation_allowed=true
    fi
  fi

  normalized="$(jq -nc \
    --arg id "$lock_id" \
    --arg created_at "$created_at" \
    --arg hostname "$owner_host" \
    --arg username "$username" \
    --arg classification "$classification" \
    --argjson pid "$pid" \
    --argjson exclusive "$exclusive" \
    --argjson age_seconds "$age_seconds" \
    --argjson matching_process_running "$matching_process_running" \
    --argjson remediation_allowed "$remediation_allowed" \
    '{id:$id,created_at:$created_at,hostname:$hostname,username:$username,pid:$pid,exclusive:$exclusive,age_seconds:$age_seconds,matching_process_running:$matching_process_running,classification:$classification,remediation_allowed:$remediation_allowed}')"
  locks_json="$(jq -c --argjson lock "$normalized" '. + [$lock]' <<<"$locks_json")"
done <<<"$lock_list"

any_backup_process_running=false
if pgrep -x restic >/dev/null 2>&1 || pgrep -x rclone >/dev/null 2>&1; then
  any_backup_process_running=true
fi

lock_ids_csv="$(jq -r 'map(.id) | sort | join(",")' <<<"$locks_json")"
all_remediation_allowed="$(jq -r 'length > 0 and all(.[]; .remediation_allowed == true)' <<<"$locks_json")"
unlock_eligible=false
unlock_confirmation=""
if [[ "$all_remediation_allowed" == true && "$any_backup_process_running" == false ]]; then
  unlock_eligible=true
  fingerprint="$(printf '%s' "$lock_ids_csv" | sha256sum | awk '{print substr($1,1,16)}')"
  unlock_confirmation="UNLOCK-${APP}-${fingerprint}"
fi
report="$(jq -nc \
  --arg app "$APP" \
  --arg hostname "$local_hostname" \
  --arg generated_at "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" \
  --arg lock_ids_csv "$lock_ids_csv" \
  --arg confirmation "$unlock_confirmation" \
  --argjson unlock_eligible "$unlock_eligible" \
  --argjson any_backup_process_running "$any_backup_process_running" \
  --argjson locks "$locks_json" \
  '{app:$app,hostname:$hostname,generated_at:$generated_at,any_backup_process_running:$any_backup_process_running,lock_count:($locks|length),locks:$locks,guarded_unlock:{eligible:$unlock_eligible,lock_ids_csv:$lock_ids_csv,confirmation:(if $unlock_eligible then $confirmation else null end)}}')"

if [[ "$MODE" == diagnose ]]; then
  printf '%s\n' "$report"
  exit 0
fi

[[ "$unlock_eligible" == true ]] || { echo 'Unlock refused: not every repository lock is a verified local stale candidate' >&2; exit 3; }
[[ "$REQUESTED_LOCK_ID" == "$lock_ids_csv" ]] || { echo 'Unlock refused: requested lock set does not exactly match the diagnosed repository locks' >&2; exit 3; }
[[ "$CONFIRMATION" == "$unlock_confirmation" ]] || { echo "Unlock refused: exact confirmation required: $unlock_confirmation" >&2; exit 3; }
[[ "$any_backup_process_running" == false ]] || { echo 'Unlock refused: a restic or rclone process is running' >&2; exit 3; }

# Intentionally no --remove-all: restic itself performs its stale-lock check.
if ! restic unlock --repo "$REPO" >/dev/null 2>&1; then
  echo 'Restic unlock failed; repository details suppressed' >&2
  exit 1
fi
if ! remaining="$(restic list locks --no-lock --repo "$REPO" 2>/dev/null)"; then
  echo 'Unable to verify locks after unlock' >&2
  exit 1
fi
[[ -z "$remaining" ]] || { echo 'Unlock command completed but repository locks remain' >&2; exit 1; }
jq -nc --arg app "$APP" --arg lock_ids_csv "$REQUESTED_LOCK_ID" --arg action unlocked '{app:$app,lock_ids_csv:$lock_ids_csv,action:$action}'
