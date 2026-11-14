#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DANDELION_CONFIG="$ROOT/hosts/dandelion/configuration.nix"
MYOSOTIS_CONFIG="$ROOT/hosts/myosotis/configuration.nix"
REPORT="$ROOT/hosts/myosotis/scripts/backup-weekly-report.sh"
ALERT_RUNBOOK="$ROOT/hosts/myosotis/alerts-runbook.md"
HOST_RUNBOOK="$ROOT/hosts/dandelion/runbook.md"
HOST_CHECK="$ROOT/hosts/dandelion/scripts/check.sh"
BACKUP_SCRIPT="$ROOT/hosts/dandelion/services/gitea/scripts/gitea-restic-backup.sh"
BACKUP_MODULE="$ROOT/hosts/dandelion/services/gitea/gitea-restic-backup.nix"
NODE_EXPORTER_MODULE="$ROOT/nix/modules/monitoring/node-exporter.nix"
RUN_NOW="$ROOT/hosts/dandelion/scripts/gitea-restic-run-now.sh"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

assert_contains() {
  local file="$1"
  local text="$2"
  grep -Fq -- "$text" "$file" || fail "$file does not contain: $text"
}

assert_not_contains() {
  local file="$1"
  local text="$2"
  if grep -Fq -- "$text" "$file"; then
    fail "$file still contains obsolete reference: $text"
  fi
}

assert_contains "$DANDELION_CONFIG" '../../nix/modules/monitoring/node-exporter.nix'
assert_contains "$DANDELION_CONFIG" '"http://magnolia:5000"'
assert_contains "$DANDELION_CONFIG" '"magnolia.cache:7MVdzDOzQsVItEh+ewmU4Ga8TOke40asmXY1p9nQhC0="'

assert_contains "$MYOSOTIS_CONFIG" '(gitea-restic|j12zdotcom-surrealdb-restic)-(backup|prune|check)[.]service'
assert_contains "$MYOSOTIS_CONFIG" '(gitea-restic|j12zdotcom-surrealdb-restic)-(backup|prune|check)[.]timer'
assert_contains "$MYOSOTIS_CONFIG" 'name="gitea-restic-backup.timer"'
assert_contains "$MYOSOTIS_CONFIG" 'name="gitea-restic-prune.timer"'
assert_contains "$MYOSOTIS_CONFIG" 'name="gitea-restic-check.timer"'
assert_not_contains "$MYOSOTIS_CONFIG" 'name="gitea-backup.timer"'
assert_not_contains "$MYOSOTIS_CONFIG" 'name="gitea-backup.service"'
assert_contains "$MYOSOTIS_CONFIG" 'uid = "dandelion-gitea-backup-failed-p0";'
assert_contains "$MYOSOTIS_CONFIG" 'uid = "dandelion-gitea-backup-stale-p0";'
assert_contains "$MYOSOTIS_CONFIG" 'for = "0s";'
assert_contains "$MYOSOTIS_CONFIG" 'priority = "p0";'
assert_contains "$MYOSOTIS_CONFIG" 'gitea_restic_backup_last_success_timestamp_seconds{host="dandelion"}'

assert_contains "$BACKUP_SCRIPT" 'gitea_restic_backup_last_run_success'
assert_contains "$BACKUP_SCRIPT" 'gitea_restic_backup_last_success_timestamp_seconds'
assert_contains "$BACKUP_MODULE" 'systemd.services.gitea-restic-metrics-seed'
assert_contains "$NODE_EXPORTER_MODULE" '"systemd" "textfile"'
assert_contains "$NODE_EXPORTER_MODULE" '--collector.textfile.directory=/var/lib/prometheus-node-exporter-text-files'
assert_contains "$RUN_NOW" 'RUN-GITEA-BACKUP-NOW'

assert_contains "$REPORT" 'NODE_BACKUP_TIMERS_REGEX="(gitea-restic|j12zdotcom-surrealdb-restic)-(backup|prune|check)[.]timer"'
assert_contains "$REPORT" 'NODE_BACKUP_SERVICES_REGEX="(gitea-restic|j12zdotcom-surrealdb-restic)-(backup|prune|check)[.]service"'
assert_not_contains "$REPORT" 'NODE_BACKUP_TIMERS_REGEX="gitea-backup.timer"'
assert_not_contains "$REPORT" 'NODE_BACKUP_SERVICES_REGEX="gitea-backup.service"'

assert_contains "$ALERT_RUNBOOK" 'gitea-restic-backup.timer gitea-restic-backup.service'
assert_contains "$HOST_RUNBOOK" 'prometheus-node-exporter.service'
assert_contains "$HOST_RUNBOOK" 'SHA256:OpCkoQB75w0H/Mmp+heCpPO8SqPjtUHyc8eyFKjPqRQ'
assert_contains "$HOST_RUNBOOK" 'SHA256:SRbMt/g/PSENemVqVlUxJKKXNELW6S0EE2QYhHdvaoc'
assert_contains "$HOST_CHECK" 'prometheus-node-exporter.service'
assert_contains "$HOST_CHECK" '(.TCP["22"] // null) == null'
assert_contains "$HOST_CHECK" '.Services["svc:gitea"].TCP["22"].TCPForward == "127.0.0.1:2222"'

shellcheck "$BACKUP_SCRIPT" "$RUN_NOW"
bash -n "$BACKUP_SCRIPT" "$RUN_NOW"

echo 'Dandelion monitoring regression checks passed'
