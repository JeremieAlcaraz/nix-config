#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
COLLECTOR="$ROOT/hosts/crocus/scripts/backup-status-metrics.sh"
INVENTORY_SRC="$ROOT/hosts/crocus/generated/backup-inventory.tsv"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# The versioned inventory must list exactly the six certified Crocus workloads.
[[ "$(wc -l <"$INVENTORY_SRC" | tr -d ' ')" == 6 ]]
for host in calendula clover bellflower fuchsia larkspur carnation; do
  grep -q "|${host}|" "$INVENTORY_SRC"
done
grep -Fq 'rclone:gdrive_crocus:calendula-reminderd' "$INVENTORY_SRC"
grep -Fq 'rclone:gdrive_crocus:larkspur-matrix-core' "$INVENTORY_SRC"

mkdir -p "$TMP/bin" "$TMP/textfile"
cat >"$TMP/inventory.tsv" <<'EOF'
app-ok|900|flower-ok|app-ok-restic-backup.timer|app-ok-restic-backup.service|rclone:gdrive_crocus:ok|active
app-down|901|flower-down|app-down-restic-backup.timer|app-down-restic-backup.service|rclone:gdrive_crocus:down|active
app-paused|902|flower-paused|app-paused-restic-backup.timer|app-paused-restic-backup.service|rclone:gdrive_crocus:paused|paused
EOF

cat >"$TMP/bin/pct" <<EOF
#!/usr/bin/env bash
set -euo pipefail
cmd="\$1"; ctid="\$2"
case "\$cmd" in
  status)
    if [[ "\$ctid" == 901 ]]; then echo "status: stopped"; else echo "status: running"; fi
    ;;
  exec)
    shift 3 # exec <ctid> --
    case "\$*" in
      *is-active*) exit 0 ;;
      *is-failed*) exit 1 ;;
      *"show -p Result"*) echo "success" ;;
      *"show -p LastTriggerUSec"*) echo "Thu 2026-07-23 02:00:00 UTC" ;;
    esac
    ;;
esac
EOF
cat >"$TMP/bin/timeout" <<'EOF'
#!/usr/bin/env bash
shift
exec "$@"
EOF
# GNU date shim: the collector targets Debian/Proxmox, but this test may run on macOS.
cat >"$TMP/bin/date" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-Is" ]]; then exec /bin/date '+%Y-%m-%dT%H:%M:%S%z'; fi
if [[ "${1:-}" == "-d" ]]; then echo 1753236000; exit 0; fi
exec /bin/date "$@"
EOF
chmod +x "$TMP/bin/pct" "$TMP/bin/timeout" "$TMP/bin/date"

PATH="$TMP/bin:$PATH" \
  TEXTFILE_DIR="$TMP/textfile" \
  METRICS_FILE="$TMP/textfile/crocus_backup_status.prom" \
  LOG_FILE="$TMP/collector.log" \
  BACKUP_INVENTORY_FILE="$TMP/inventory.tsv" \
  "$COLLECTOR"

PROM="$TMP/textfile/crocus_backup_status.prom"
[[ -s "$PROM" ]]
grep -Fq 'crocus_backup_timer_active{app="app-ok",ctid="900",ct_host="flower-ok"' "$PROM"
grep -Eq 'crocus_backup_timer_active\{app="app-ok"[^}]*\} 1' "$PROM"
grep -Eq 'crocus_backup_service_failed\{app="app-ok"[^}]*\} 0' "$PROM"
grep -Eq 'crocus_backup_check_success\{app="app-ok"[^}]*\} 1' "$PROM"
grep -Eq 'crocus_backup_timer_last_trigger_seconds\{app="app-ok"[^}]*\} [1-9]' "$PROM"
# A stopped CT must surface check failure without marking the timer active.
grep -Eq 'crocus_backup_check_success\{app="app-down"[^}]*\} 0' "$PROM"
grep -Eq 'crocus_backup_timer_active\{app="app-down"[^}]*\} 0' "$PROM"
# A paused workload is compliant without being active.
grep -Eq 'crocus_backup_paused\{app="app-paused"[^}]*\} 1' "$PROM"
grep -Eq 'crocus_backup_expected_active\{app="app-paused"[^}]*\} 0' "$PROM"
grep -Eq '^crocus_backup_status_collector_last_run_seconds [1-9]' "$PROM"

# The installer dry-run must not touch SSH.
cat >"$TMP/bin/ssh" <<'EOF'
#!/usr/bin/env bash
echo "ssh must not run during dry-run" >&2
exit 99
EOF
chmod +x "$TMP/bin/ssh"
dry_out="$(PATH="$TMP/bin:$PATH" "$ROOT/hosts/crocus/scripts/install-backup-status-metrics.sh" dry-run)"
grep -Fq 'DRY RUN: no SSH connection' <<<"$dry_out"

# The weekly report must reference the Crocus metrics path.
grep -Fq 'crocus_backup_timer_active{host="crocus"}' "$ROOT/hosts/myosotis/scripts/backup-weekly-report.sh"
grep -Fq 'Backups récents — Crocus' "$ROOT/hosts/myosotis/scripts/backup-weekly-report.sh"
bash -n "$ROOT/hosts/myosotis/scripts/backup-weekly-report.sh"

echo "crocus backup status metrics tests: OK"
