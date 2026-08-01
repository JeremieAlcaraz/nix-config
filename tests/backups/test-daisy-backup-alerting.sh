#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
REPORT="$ROOT/hosts/myosotis/scripts/backup-weekly-report.sh"
CONFIG="$ROOT/hosts/myosotis/configuration.nix"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"

cat >"$TMP/bin/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
args="$*"
result='[]'
metric='{"app":"garage","ct_host":"lotus","timer":"garage-restic-backup.timer","service":"garage-restic-backup.service","expected_state":"active"}'
custom_metric='{"app":"gitea","ct_host":"dandelion","timer":"gitea-restic-backup.timer","service":"gitea-restic-backup.service","expected_state":"active"}'
rows() { printf '{"data":{"result":[{"metric":%s,"value":[2000000000,"%s"]},{"metric":%s,"value":[2000000000,"%s"]}]}}\n' "$metric" "$1" "$custom_metric" "$2"; }
case "$args" in
  *'daisy_backup_timer_active'*) rows 1 0 ;;
  *'daisy_backup_service_failed'*) rows 0 0 ;;
  *'daisy_backup_check_success'*) rows 1 1 ;;
  *'daisy_backup_paused'*) rows 0 0 ;;
  *'daisy_backup_timer_last_trigger_seconds'*) rows 3600 0 ;;
  *'daisy_backup_shared_contract'*) rows 1 0 ;;
  *'daisy_backup_partial_failure'*) rows 0 0 ;;
  *'daisy_backup_snapshot_success'*) rows 1 0 ;;
  *'daisy_backup_prune_success'*) rows 1 0 ;;
  *'daisy_backup_last_duration_seconds'*) rows 14.37 0 ;;
  *'daisy_backup_last_processed_bytes'*) rows 1409790527 0 ;;
  *'daisy_backup_repository_lock_count'*) rows 0 0 ;;
  *'daisy_backup_cache_present'*) rows 1 0 ;;
  *'daisy_backup_cache_mode_compliant'*) rows 1 0 ;;
  *'daisy_backup_cache_owner_compliant'*) rows 1 0 ;;
  *'daisy_backup_cache_size_bytes'*) rows 104857600 0 ;;
  *) printf '{"data":{"result":%s}}\n' "$result" ;;
esac
EOF
chmod +x "$TMP/bin/curl"

output="$(PATH="$TMP/bin:$PATH" \
  GRAFANA_PASSWORD_FILE="$TMP/missing-grafana-password" \
  VM_URL=http://fixture.invalid \
  bash "$REPORT" --stdout)"
grep -Fq 'Garage / S3' <<<"$output"
grep -Fq 'snapshot=1 prune=1' <<<"$output"
grep -Fq 'données=1.3 GiB' <<<"$output"
grep -Fq 'cache=100.0 MiB' <<<"$output"
grep -Fq 'gitea            dandelion' <<<"$output"
grep -Fq 'contrat custom — suivi spécifique' <<<"$output"
if grep -Fq '❌ gitea' <<<"$output"; then
  echo 'custom workload was incorrectly treated as a shared Daisy failure' >&2
  exit 1
fi
if grep -Eq 'gdrive_capsule|rclone:' <<<"$output"; then
  echo 'repository information leaked into weekly report' >&2
  exit 1
fi

# Alert rules must keep total failure, partial failure, stale locks, cache drift
# and stale/missing status artifacts separate.
for uid in \
  daisy-backup-noncompliant \
  daisy-backup-collector-stale \
  daisy-backup-snapshot-failed \
  daisy-backup-prune-partial-failure \
  daisy-restic-lock-stale \
  daisy-restic-cache-noncompliant \
  daisy-backup-status-stale; do
  grep -Fq "uid = \"$uid\";" "$CONFIG"
done
grep -Fq 'daisy_backup_partial_failure{host="daisy",expected_state="active"} == 1' "$CONFIG"
grep -Fq 'daisy_backup_oldest_lock_age_seconds{host="daisy",expected_state="active"} > 3600' "$CONFIG"
grep -Fq 'daisy_backup_cache_size_bytes{host="daisy",expected_state="active"} > 1073741824' "$CONFIG"
grep -Fq 'daisy_backup_check_success{host="daisy",expected_state="active"} == 1' "$CONFIG"
grep -Fq 'daisy_backup_shared_contract{host="daisy"} == 1' "$CONFIG"

bash -n "$REPORT"
echo 'Daisy backup alerting/report tests: OK'
