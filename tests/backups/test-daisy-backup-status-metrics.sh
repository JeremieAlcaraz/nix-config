#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COLLECTOR="$ROOT/hosts/daisy/scripts/backup-status-metrics.sh"
DEPLOY="$ROOT/hosts/daisy/scripts/deploy-backup-status-metrics.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/textfile"

cat >"$TMP/inventory.tsv" <<'EOF'
app-ok|900|flower-ok|app-ok-restic-backup.timer|app-ok-restic-backup.service|rclone:gdrive_capsule:secret-ok|active
app-partial|901|flower-partial|app-partial-restic-backup.timer|app-partial-restic-backup.service|rclone:gdrive_capsule:secret-partial|active
app-custom|902|flower-custom|app-custom-restic-backup.timer|app-custom-restic-backup.service|rclone:gdrive_capsule:secret-custom|active
app-paused|903|flower-paused|app-paused-restic-backup.timer|app-paused-restic-backup.service|rclone:gdrive_capsule:secret-paused|paused
app-down|904|flower-down|app-down-restic-backup.timer|app-down-restic-backup.service|rclone:gdrive_capsule:secret-down|active
EOF

cat >"$TMP/bin/lxc-info" <<'EOF'
#!/usr/bin/env bash
ctid=""
while [[ $# -gt 0 ]]; do case "$1" in -n) ctid="$2"; shift 2 ;; *) shift ;; esac; done
case "$ctid" in 903|904) echo STOPPED ;; *) echo RUNNING ;; esac
EOF

cat >"$TMP/bin/lxc-attach" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
ctid=""
while [[ $# -gt 0 ]]; do
  case "$1" in -n) ctid="$2"; shift 2 ;; --) shift; break ;; *) shift ;;
  esac
done
if [[ "${1:-}" == systemctl ]]; then
  shift
  if [[ "${1:-}" == is-active ]]; then exit 0; fi
  if [[ "${1:-}" == is-failed ]]; then [[ "$ctid" == 901 ]]; exit; fi
  if [[ "${1:-}" == show ]]; then
    args="$*"
    case "$args" in
      *ActiveState*) echo inactive ;;
      *Result*) [[ "$ctid" == 901 ]] && echo exit-code || echo success ;;
      *LastTriggerUSec*) echo 'Fri 2026-07-31 02:00:00 UTC' ;;
    esac
    exit 0
  fi
fi
# Shared-contract snapshot. Consume the embedded script without executing it.
cat >/dev/null
case "$ctid" in
  900) printf '1\t1\t1\t1900000000\tcompleted\t1\t1\t0\t12.5\t4096\t1\t1900000000\t1\tcompleted\t1\t0\t0\t1\t1\t1\t1048576\n' ;;
  901) printf '1\t1\t1\t1899990000\tsnapshot_succeeded_prune_failed\t1\t0\t1\t25\t8192\t1\t1899990000\t1\tcompleted\t1\t2\t90000\t1\t0\t1\t536870912\n' ;;
  902) printf '0\t1\t0\t0\tunknown\t0\t0\t0\t0\t0\t0\t0\t0\tunknown\t0\t0\t0\t1\t1\t1\t2048\n' ;;
  *) exit 1 ;;
esac
EOF

cat >"$TMP/bin/timeout" <<'EOF'
#!/usr/bin/env bash
shift
exec "$@"
EOF
cat >"$TMP/bin/date" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == -Is ]]; then echo '2033-05-18T03:33:20+00:00'; exit 0; fi
if [[ "${1:-}" == -d ]]; then echo 1900000000; exit 0; fi
if [[ "${1:-}" == +%s ]]; then echo 2000000000; exit 0; fi
exec /bin/date "$@"
EOF
chmod +x "$TMP/bin/lxc-info" "$TMP/bin/lxc-attach" "$TMP/bin/timeout" "$TMP/bin/date"

PATH="$TMP/bin:$PATH" \
  TEXTFILE_DIR="$TMP/textfile" \
  METRICS_FILE="$TMP/textfile/daisy_backup_status.prom" \
  LOG_FILE="$TMP/collector.log" \
  BACKUP_INVENTORY_FILE="$TMP/inventory.tsv" \
  "$COLLECTOR"

PROM="$TMP/textfile/daisy_backup_status.prom"
[[ -s "$PROM" ]]
# Existing timer/service contract remains.
grep -Eq 'daisy_backup_timer_active\{[^}]*app="app-ok"[^}]*\} 1' "$PROM"
grep -Eq 'daisy_backup_service_failed\{[^}]*app="app-partial"[^}]*\} 1' "$PROM"
grep -Eq 'daisy_backup_paused\{[^}]*app="app-paused"[^}]*\} 1' "$PROM"
grep -Eq 'daisy_backup_check_success\{[^}]*app="app-down"[^}]*\} 0' "$PROM"
# New outcome and artifact metrics distinguish complete and partial runs.
grep -Eq 'daisy_backup_outcome\{[^}]*app="app-ok"[^}]*outcome="completed"[^}]*\} 1' "$PROM"
grep -Eq 'daisy_backup_partial_failure\{[^}]*app="app-partial"[^}]*\} 1' "$PROM"
grep -Eq 'daisy_backup_snapshot_success\{[^}]*app="app-partial"[^}]*\} 1' "$PROM"
grep -Eq 'daisy_backup_prune_success\{[^}]*app="app-partial"[^}]*\} 0' "$PROM"
grep -Eq 'daisy_backup_repository_lock_count\{[^}]*app="app-partial"[^}]*\} 2' "$PROM"
grep -Eq 'daisy_backup_oldest_lock_age_seconds\{[^}]*app="app-partial"[^}]*\} 90000' "$PROM"
grep -Eq 'daisy_backup_cache_mode_compliant\{[^}]*app="app-partial"[^}]*\} 0' "$PROM"
grep -Eq 'daisy_backup_cache_size_bytes\{[^}]*app="app-partial"[^}]*\} 536870912' "$PROM"
# Custom implementations are visible but excluded from the shared artifact contract.
grep -Eq 'daisy_backup_shared_contract\{[^}]*app="app-custom"[^}]*\} 0' "$PROM"
# Repository URLs and paths must never become metric labels or values.
if grep -Eq 'repo=|gdrive_capsule|secret-(ok|partial|custom|paused|down)' "$PROM"; then
  echo 'repository information leaked into Prometheus metrics' >&2
  exit 1
fi
# Basic text-format and numeric-value validation.
python3 - "$PROM" <<'PY'
import re, sys
metric = re.compile(r'^[a-zA-Z_:][a-zA-Z0-9_:]*(\{[^}]*\})? [-+]?(?:[0-9]+(?:\.[0-9]+)?|\.[0-9]+)$')
for number, line in enumerate(open(sys.argv[1]), 1):
    line = line.rstrip('\n')
    if not line or line.startswith('#'):
        continue
    assert metric.match(line), (number, line)
PY

grep -Fq 'TimeoutStartSec=4m' "$ROOT/hosts/daisy/systemd/daisy-backup-status-metrics.service"
grep -Fq 'IOSchedulingClass=idle' "$ROOT/hosts/daisy/systemd/daisy-backup-status-metrics.service"
cat >"$TMP/bin/ssh" <<'EOF'
#!/usr/bin/env bash
echo 'ssh must not run during metrics deploy dry-run' >&2
exit 99
EOF
chmod +x "$TMP/bin/ssh"
deploy_plan="$(PATH="$TMP/bin:$PATH" "$DEPLOY" dry-run)"
grep -Fq 'DRY RUN: no SSH connection' <<<"$deploy_plan"
grep -Fq "apply requires exact confirmation" "$DEPLOY"
bash -n "$COLLECTOR" "$DEPLOY"
echo 'Daisy backup status metrics tests: OK'
