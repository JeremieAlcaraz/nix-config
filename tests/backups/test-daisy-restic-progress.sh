#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PARSER="$ROOT/hosts/daisy/scripts/app-restic-json-progress.sh"
BACKUP="$ROOT/hosts/daisy/scripts/app-restic-backup.sh"
TRIGGER="$ROOT/hosts/daisy/scripts/app-restic-trigger-remote.sh"
DIAGNOSTIC="$ROOT/hosts/daisy/scripts/app-restic-lock-diagnostics.sh"
LOCKS="$ROOT/hosts/daisy/scripts/app-restic-locks.sh"
INSTALLER="$ROOT/hosts/daisy/scripts/app-restic-install.sh"
CERTIFIER="$ROOT/hosts/anemone/scripts/certify-pocketbase-s3.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/state" "$TMP/source" "$TMP/cache"
printf 'fixture-password\n' >"$TMP/password"

mode_of() {
  if stat -f '%Lp' "$1" >/dev/null 2>&1; then
    stat -f '%Lp' "$1"
  else
    stat -c '%a' "$1"
  fi
}

# Official Restic JSON-lines status and summary fields are normalized without paths.
cat >"$TMP/restic.jsonl" <<'EOF'
{"message_type":"status","seconds_elapsed":2,"seconds_remaining":6,"percent_done":0.25,"total_files":8,"files_done":2,"total_bytes":400,"bytes_done":100,"error_count":0,"current_files":["/secret/customer-path"]}
{"message_type":"status","seconds_elapsed":32,"seconds_remaining":0,"percent_done":1,"total_files":8,"files_done":8,"total_bytes":400,"bytes_done":400,"error_count":0}
{"message_type":"summary","snapshot_id":"abcdef0123456789","files_new":2,"files_changed":1,"files_unmodified":5,"data_added":120,"data_added_packed":90,"total_files_processed":8,"total_bytes_processed":400,"total_duration":33.5,"backup_start":"2026-07-31T10:00:00Z","backup_end":"2026-07-31T10:00:33Z"}
EOF
APP_NAME=garage PROGRESS_FILE="$TMP/state/progress.json" STATUS_FILE="$TMP/state/status.json" LOG_FILE="$TMP/parser.log" PROGRESS_INTERVAL_SECONDS=30 "$PARSER" <"$TMP/restic.jsonl"
jq -e '.state == "completed" and .snapshot_id == "abcdef0123456789" and .total_bytes_processed == 400' "$TMP/state/status.json" >/dev/null
[[ "$(mode_of "$TMP/state/status.json")" == 600 ]]
[[ "$(grep -c '\[PROGRESS\]' "$TMP/parser.log")" == 2 ]]
if grep -q 'customer-path' "$TMP/parser.log" "$TMP/state/progress.json" "$TMP/state/status.json"; then
  echo 'per-file path leaked from Restic progress' >&2
  exit 1
fi

# The complete backup wrapper creates/reuses the cache, emits a final artifact,
# and never logs a repository URL that could contain credentials.
cat >"$TMP/bin/restic" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  backup)
    cat "$RESTIC_FIXTURE"
    ;;
  forget)
    if [[ "${RESTIC_FORGET_FAIL:-0}" == 1 ]]; then
      echo 'repository is already locked' >&2
      exit 11
    fi
    echo 'forget/prune fixture complete'
    ;;
  list)
    [[ ! -e "${RESTIC_UNLOCKED_FILE:-/nonexistent}" ]] || exit 0
    if [[ -n "${RESTIC_LOCK_IDS:-}" ]]; then tr ',' '\n' <<<"$RESTIC_LOCK_IDS"; else printf '%s\n' "${RESTIC_LOCK_ID:-lock-fixture}"; fi
    ;;
  cat)
    jq -nc \
      --arg time "${RESTIC_LOCK_TIME:-2026-07-19T10:00:00Z}" \
      --arg hostname "${RESTIC_LOCK_HOST:-$(hostname -s)}" \
      --arg username root \
      --argjson pid "${RESTIC_LOCK_PID:-66332}" \
      '{time:$time,exclusive:true,hostname:$hostname,username:$username,pid:$pid}'
    ;;
  unlock)
    : >"$RESTIC_UNLOCKED_FILE"
    ;;
  *) exit 2 ;;
esac
EOF
cat >"$TMP/bin/install" <<'EOF'
#!/usr/bin/env bash
args=()
skip=0
for arg in "$@"; do
  if [[ $skip == 1 ]]; then skip=0; continue; fi
  case "$arg" in -o|-g) skip=1 ;; *) args+=("$arg") ;; esac
done
exec /usr/bin/install "${args[@]}"
EOF
chmod +x "$TMP/bin/restic" "$TMP/bin/install"
rm -f "$TMP/state/progress.json" "$TMP/state/status.json" "$TMP/backup.log"
PATH="$TMP/bin:$PATH" RESTIC_FIXTURE="$TMP/restic.jsonl" APP_NAME=garage \
  RESTIC_REPO='rclone:credential@example.invalid:secret-repository' RESTIC_SOURCE="$TMP/source" \
  RESTIC_PASSWORD_FILE="$TMP/password" RESTIC_CACHE_DIR="$TMP/cache" STATE_DIR="$TMP/state" \
  PROGRESS_FILE="$TMP/state/progress.json" STATUS_FILE="$TMP/state/status.json" \
  PROGRESS_PARSER="$PARSER" LOG_FILE="$TMP/backup.log" "$BACKUP"
jq -e '.state == "completed" and .prune_state == "completed"' "$TMP/state/status.json" >/dev/null
jq -e '.source == "successful_prune" and .lock_count == 0 and (.locks | length) == 0' "$TMP/state/locks.json" >/dev/null
[[ "$(mode_of "$TMP/state/locks.json")" == 600 ]]
[[ "$(mode_of "$TMP/cache")" == 700 ]]
if grep -q 'credential@example.invalid' "$TMP/backup.log"; then
  echo 'repository value leaked into backup log' >&2
  exit 1
fi

# Test the remote trigger contract with a fake systemd implementation.
cat >"$TMP/bin/stat" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == -c && "${2:-}" == %Y ]]; then
  if /usr/bin/stat -c %Y "$3" >/dev/null 2>&1; then
    /usr/bin/stat -c %Y "$3"
  else
    /usr/bin/stat -f %m "$3"
  fi
else
  exec /usr/bin/stat "$@"
fi
EOF
cat >"$TMP/bin/sleep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat >"$TMP/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$SYSTEMCTL_LOG"
if [[ "$1" == show && "$*" == *ActiveState* ]]; then
  count=0; [[ ! -f "$SYSTEMCTL_COUNT" ]] || count="$(cat "$SYSTEMCTL_COUNT")"
  count=$((count + 1)); printf '%s' "$count" >"$SYSTEMCTL_COUNT"
  case "$SYSTEMCTL_SCENARIO" in
    existing) if (( count < 3 )); then echo active; else echo inactive; fi ;;
    timeout) echo active ;;
    new|failed|prune_failed) echo inactive ;;
  esac
  exit 0
fi
if [[ "$1" == show && "$*" == *Result* ]]; then
  [[ "$SYSTEMCTL_SCENARIO" == failed || "$SYSTEMCTL_SCENARIO" == prune_failed ]] && echo exit-code || echo success
  exit 0
fi
exit 0
EOF
chmod +x "$TMP/bin/stat" "$TMP/bin/sleep" "$TMP/bin/systemctl"
trigger_case() {
  local scenario="$1" max_wait="$2" status_state="$3"
  local root="$TMP/trigger-$scenario"
  mkdir -p "$root/demo-restic-backup"
  jq -nc --arg state "$status_state" '{state:$state,snapshot_id:"snapshot-fixture",total_files_processed:3,total_bytes_processed:99,total_duration:1}' >"$root/demo-restic-backup/status.json"
  jq -nc '{state:"running",phase:"backing_up",percent_done:0.5,files_done:1,total_files:2,bytes_done:50,total_bytes:100}' >"$root/demo-restic-backup/progress.json"
  rm -f "$TMP/$scenario.count" "$TMP/$scenario.log"
  PATH="$TMP/bin:$PATH" RESTIC_STATUS_ROOT="$root" SYSTEMCTL_SCENARIO="$scenario" \
    SYSTEMCTL_COUNT="$TMP/$scenario.count" SYSTEMCTL_LOG="$TMP/$scenario.log" \
    "$TRIGGER" demo "$max_wait" 0
}
existing_json="$(trigger_case existing 10 completed)"
jq -e '.state == "completed" and .followed_existing == true' <<<"$existing_json" >/dev/null
if grep -q 'start --no-block' "$TMP/existing.log"; then
  echo 'existing backup was started a second time' >&2
  exit 1
fi
timeout_json="$(trigger_case timeout 0 completed)"
jq -e '.state == "timed_out_but_running" and .backup_continues == true' <<<"$timeout_json" >/dev/null
if grep -q 'start --no-block' "$TMP/timeout.log"; then
  echo 'timed-out existing backup was started a second time' >&2
  exit 1
fi
new_json="$(trigger_case new 10 completed)"
jq -e '.state == "completed" and .followed_existing == false' <<<"$new_json" >/dev/null
[[ "$(grep -c 'start --no-block' "$TMP/new.log")" == 1 ]]
if trigger_case failed 10 failed >"$TMP/failed.json"; then
  echo 'expected failed systemd result to fail' >&2
  exit 1
fi
jq -e '.state == "failed" and .systemd_result == "exit-code"' "$TMP/failed.json" >/dev/null
if trigger_case prune_failed 10 snapshot_succeeded_prune_failed >"$TMP/prune-trigger.json"; then
  echo 'expected snapshot/prune partial failure to return non-zero' >&2
  exit 1
fi
jq -e '.state == "snapshot_succeeded_prune_failed" and .systemd_result == "exit-code"' "$TMP/prune-trigger.json" >/dev/null

# Lock diagnostics classify ownership/age/process state and never unlock by default.
mkdir -p "$TMP/lock-bin"
cat >"$TMP/lock-bin/date" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == +%s ]]; then echo 2000000000; exit 0; fi
if [[ "${1:-}" == -d ]]; then echo 1900000000; exit 0; fi
if [[ "${1:-}" == -u ]]; then echo '2033-05-18T03:33:20Z'; exit 0; fi
exec /bin/date "$@"
EOF
cat >"$TMP/lock-bin/ps" <<'EOF'
#!/usr/bin/env bash
[[ "${LOCK_PROCESS_RUNNING:-0}" == 1 ]] || exit 1
echo restic
EOF
cat >"$TMP/lock-bin/pgrep" <<'EOF'
#!/usr/bin/env bash
[[ "${LOCK_PROCESS_RUNNING:-0}" == 1 ]]
EOF
chmod +x "$TMP/lock-bin/date" "$TMP/lock-bin/ps" "$TMP/lock-bin/pgrep"
rm -f "$TMP/unlocked"
lock_report="$(PATH="$TMP/lock-bin:$TMP/bin:$PATH" RESTIC_FIXTURE="$TMP/restic.jsonl" RESTIC_UNLOCKED_FILE="$TMP/unlocked" RESTIC_PASSWORD_FILE="$TMP/password" "$DIAGNOSTIC" garage fixture-repo diagnose)"
jq -e '.lock_count == 1 and .any_backup_process_running == false and .locks[0].classification == "stale_candidate" and .locks[0].remediation_allowed == true and .guarded_unlock.eligible == true' <<<"$lock_report" >/dev/null
lock_set="$(jq -er .guarded_unlock.lock_ids_csv <<<"$lock_report")"
unlock_confirmation="$(jq -er .guarded_unlock.confirmation <<<"$lock_report")"
[[ ! -e "$TMP/unlocked" ]]
if PATH="$TMP/lock-bin:$TMP/bin:$PATH" RESTIC_FIXTURE="$TMP/restic.jsonl" RESTIC_UNLOCKED_FILE="$TMP/unlocked" RESTIC_PASSWORD_FILE="$TMP/password" "$DIAGNOSTIC" garage fixture-repo unlock "$lock_set" WRONG >/dev/null 2>&1; then
  echo 'unlock accepted without exact confirmation' >&2
  exit 1
fi
PATH="$TMP/lock-bin:$TMP/bin:$PATH" RESTIC_FIXTURE="$TMP/restic.jsonl" RESTIC_UNLOCKED_FILE="$TMP/unlocked" RESTIC_PASSWORD_FILE="$TMP/password" "$DIAGNOSTIC" garage fixture-repo unlock "$lock_set" "$unlock_confirmation" | jq -e '.action == "unlocked"' >/dev/null
[[ -e "$TMP/unlocked" ]]
rm -f "$TMP/unlocked"
multi_report="$(PATH="$TMP/lock-bin:$TMP/bin:$PATH" RESTIC_LOCK_IDS=lock-a,lock-b RESTIC_FIXTURE="$TMP/restic.jsonl" RESTIC_UNLOCKED_FILE="$TMP/unlocked" RESTIC_PASSWORD_FILE="$TMP/password" "$DIAGNOSTIC" garage fixture-repo diagnose)"
jq -e '.lock_count == 2 and .guarded_unlock.eligible == true' <<<"$multi_report" >/dev/null
multi_set="$(jq -er .guarded_unlock.lock_ids_csv <<<"$multi_report")"
multi_confirmation="$(jq -er .guarded_unlock.confirmation <<<"$multi_report")"
PATH="$TMP/lock-bin:$TMP/bin:$PATH" RESTIC_LOCK_IDS=lock-a,lock-b RESTIC_FIXTURE="$TMP/restic.jsonl" RESTIC_UNLOCKED_FILE="$TMP/unlocked" RESTIC_PASSWORD_FILE="$TMP/password" "$DIAGNOSTIC" garage fixture-repo unlock "$multi_set" "$multi_confirmation" | jq -e '.action == "unlocked"' >/dev/null
[[ -e "$TMP/unlocked" ]]
rm -f "$TMP/unlocked"
active_report="$(PATH="$TMP/lock-bin:$TMP/bin:$PATH" LOCK_PROCESS_RUNNING=1 RESTIC_FIXTURE="$TMP/restic.jsonl" RESTIC_UNLOCKED_FILE="$TMP/unlocked" RESTIC_PASSWORD_FILE="$TMP/password" "$DIAGNOSTIC" garage fixture-repo diagnose)"
jq -e '.any_backup_process_running == true and .locks[0].classification == "active_local_process" and .locks[0].remediation_allowed == false' <<<"$active_report" >/dev/null

# A successful snapshot followed by failed prune is retained and fails closed
# with exit 4, while diagnostics remain read-only.
rm -f "$TMP/state/progress.json" "$TMP/state/status.json" "$TMP/state/locks.json" "$TMP/unlocked"
if PATH="$TMP/lock-bin:$TMP/bin:$PATH" RESTIC_FIXTURE="$TMP/restic.jsonl" RESTIC_FORGET_FAIL=1 RESTIC_UNLOCKED_FILE="$TMP/unlocked" \
  APP_NAME=garage RESTIC_REPO='rclone:credential@example.invalid:secret-repository' RESTIC_SOURCE="$TMP/source" \
  RESTIC_PASSWORD_FILE="$TMP/password" RESTIC_CACHE_DIR="$TMP/cache" STATE_DIR="$TMP/state" \
  PROGRESS_FILE="$TMP/state/progress.json" STATUS_FILE="$TMP/state/status.json" LOCK_STATUS_FILE="$TMP/state/locks.json" \
  PROGRESS_PARSER="$PARSER" LOCK_DIAGNOSTIC="$DIAGNOSTIC" LOG_FILE="$TMP/prune-failed.log" "$BACKUP"; then
  echo 'expected prune failure to return exit 4' >&2
  exit 1
else
  [[ "$?" == 4 ]]
fi
jq -e '.state == "snapshot_succeeded_prune_failed" and .prune_state == "failed" and .snapshot_id == "abcdef0123456789"' "$TMP/state/status.json" >/dev/null
jq -e '.locks[0].classification == "stale_candidate"' "$TMP/state/locks.json" >/dev/null
[[ "$(mode_of "$TMP/state/locks.json")" == 600 ]]
[[ ! -e "$TMP/unlocked" ]]
if grep -q 'credential@example.invalid' "$TMP/prune-failed.log"; then
  echo 'repository value leaked from prune failure' >&2
  exit 1
fi

# Installation and MimiFit integration remain declarative and bounded.
grep -Fq "install -d -o root -g root -m 0700 /root/.cache/restic '/var/lib/\${APP}-restic-backup'" "$INSTALLER"
grep -Fq 'UMask=0077' "$INSTALLER"
grep -Fq 'RestartPreventExitStatus=4' "$INSTALLER"
grep -Fq '99-daisy-restic-pre-backup.conf' "$INSTALLER"
grep -Fq "rm -f '/etc/systemd/system/\${SERVICE}.d/prepare.conf'" "$INSTALLER"
grep -Fq 'RESTIC_PROGRESS_FPS=0.1' "$INSTALLER"
grep -Fq 'restic-trigger.sh' "$INSTALLER"
grep -Fq 'restic-lock-diagnostics.sh' "$INSTALLER"
grep -Fq 'app-restic-run.sh" garage' "$CERTIFIER"
grep -Fq 'pre_backup: /opt/daisy-apps/content/prepare-backup-source.sh' "$ROOT/hosts/azalea/services/content/backup/config.yaml"
[[ ! -e "$ROOT/hosts/azalea/services/content/content-restic-backup.override.conf" ]]
# shellcheck disable=SC2016
if grep -Fq 'systemctl start "$service"' "$CERTIFIER"; then
  echo 'certifier still contains a blocking systemctl start' >&2
  exit 1
fi

for script in "$PARSER" "$BACKUP" "$TRIGGER" "$DIAGNOSTIC" "$LOCKS" "$ROOT/hosts/daisy/scripts/app-restic-run.sh" "$INSTALLER" "$ROOT/hosts/daisy/scripts/app-restic-status.sh" "$CERTIFIER"; do
  bash -n "$script"
done

echo 'daisy restic progress tests: OK'
