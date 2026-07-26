#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DANDELION_CONFIG="$ROOT/hosts/dandelion/configuration.nix"
MYOSOTIS_CONFIG="$ROOT/hosts/myosotis/configuration.nix"
REPORT="$ROOT/hosts/myosotis/scripts/backup-weekly-report.sh"
ALERT_RUNBOOK="$ROOT/docs/RUNBOOK-ALERTES.md"
HOST_RUNBOOK="$ROOT/hosts/dandelion/runbook.md"
HOST_CHECK="$ROOT/hosts/dandelion/scripts/check.sh"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

assert_contains() {
  local file="$1"
  local text="$2"
  grep -Fq "$text" "$file" || fail "$file does not contain: $text"
}

assert_not_contains() {
  local file="$1"
  local text="$2"
  if grep -Fq "$text" "$file"; then
    fail "$file still contains obsolete reference: $text"
  fi
}

assert_contains "$DANDELION_CONFIG" '../../nix/modules/monitoring/node-exporter.nix'
assert_contains "$DANDELION_CONFIG" '"http://magnolia:5000"'
assert_contains "$DANDELION_CONFIG" '"magnolia.cache:7MVdzDOzQsVItEh+ewmU4Ga8TOke40asmXY1p9nQhC0="'

assert_contains "$MYOSOTIS_CONFIG" 'gitea-restic-(backup|prune|check)[.]service'
assert_contains "$MYOSOTIS_CONFIG" 'gitea-restic-(backup|prune|check)[.]timer'
assert_contains "$MYOSOTIS_CONFIG" 'name="gitea-restic-backup.timer"'
assert_contains "$MYOSOTIS_CONFIG" 'name="gitea-restic-prune.timer"'
assert_contains "$MYOSOTIS_CONFIG" 'name="gitea-restic-check.timer"'
assert_not_contains "$MYOSOTIS_CONFIG" 'name="gitea-backup.timer"'
assert_not_contains "$MYOSOTIS_CONFIG" 'name="gitea-backup.service"'

assert_contains "$REPORT" 'NODE_BACKUP_TIMERS_REGEX="gitea-restic-(backup|prune|check)[.]timer"'
assert_contains "$REPORT" 'NODE_BACKUP_SERVICES_REGEX="gitea-restic-(backup|prune|check)[.]service"'
assert_not_contains "$REPORT" 'NODE_BACKUP_TIMERS_REGEX="gitea-backup.timer"'
assert_not_contains "$REPORT" 'NODE_BACKUP_SERVICES_REGEX="gitea-backup.service"'

assert_contains "$ALERT_RUNBOOK" 'gitea-restic-backup.timer gitea-restic-backup.service'
assert_contains "$HOST_RUNBOOK" 'prometheus-node-exporter.service'
assert_contains "$HOST_RUNBOOK" 'SHA256:OpCkoQB75w0H/Mmp+heCpPO8SqPjtUHyc8eyFKjPqRQ'
assert_contains "$HOST_RUNBOOK" 'SHA256:SRbMt/g/PSENemVqVlUxJKKXNELW6S0EE2QYhHdvaoc'
assert_contains "$HOST_CHECK" 'prometheus-node-exporter.service'
assert_contains "$HOST_CHECK" '(.TCP["22"] // null) == null'
assert_contains "$HOST_CHECK" '.Services["svc:gitea"].TCP["22"].TCPForward == "127.0.0.1:2222"'

echo 'Dandelion monitoring regression checks passed'
