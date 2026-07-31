#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PARSER="$ROOT/hosts/daisy/scripts/app-restic-json-progress.sh"
BACKUP="$ROOT/hosts/daisy/scripts/app-restic-backup.sh"
TRIGGER="$ROOT/hosts/daisy/scripts/app-restic-trigger-remote.sh"
INSTALLER="$ROOT/hosts/daisy/scripts/app-restic-install.sh"
CERTIFIER="$ROOT/hosts/anemone/scripts/certify-pocketbase-s3.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/state" "$TMP/source" "$TMP/cache"
printf 'fixture-password\n' >"$TMP/password"

mode_of() {
  stat -f '%Lp' "$1" 2>/dev/null || stat -c '%a' "$1"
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
if [[ "$1" == backup ]]; then
  cat "$RESTIC_FIXTURE"
  exit 0
fi
if [[ "$1" == forget ]]; then
  echo 'forget/prune fixture complete'
  exit 0
fi
exit 2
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
[[ "$(mode_of "$TMP/cache")" == 700 ]]
if grep -q 'credential@example.invalid' "$TMP/backup.log"; then
  echo 'repository value leaked into backup log' >&2
  exit 1
fi

# Test the remote trigger contract with a fake systemd implementation.
cat >"$TMP/bin/stat" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == -c && "${2:-}" == %Y ]]; then /usr/bin/stat -f %m "$3"; else exec /usr/bin/stat "$@"; fi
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
    new|failed) echo inactive ;;
  esac
  exit 0
fi
if [[ "$1" == show && "$*" == *Result* ]]; then
  [[ "$SYSTEMCTL_SCENARIO" == failed ]] && echo exit-code || echo success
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

# Installation and MimiFit integration remain declarative and bounded.
grep -Fq "install -d -o root -g root -m 0700 /root/.cache/restic '/var/lib/\${APP}-restic-backup'" "$INSTALLER"
grep -Fq 'UMask=0077' "$INSTALLER"
grep -Fq 'RESTIC_PROGRESS_FPS=0.1' "$INSTALLER"
grep -Fq 'restic-trigger.sh' "$INSTALLER"
grep -Fq 'app-restic-run.sh" garage' "$CERTIFIER"
# shellcheck disable=SC2016
if grep -Fq 'systemctl start "$service"' "$CERTIFIER"; then
  echo 'certifier still contains a blocking systemctl start' >&2
  exit 1
fi

for script in "$PARSER" "$BACKUP" "$TRIGGER" "$ROOT/hosts/daisy/scripts/app-restic-run.sh" "$INSTALLER" "$ROOT/hosts/daisy/scripts/app-restic-status.sh" "$CERTIFIER"; do
  bash -n "$script"
done

echo 'daisy restic progress tests: OK'
