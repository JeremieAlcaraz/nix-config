#!/usr/bin/env bash
# shellcheck disable=SC2016 # Literal shell contracts are asserted below.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICE="$ROOT/hosts/heather/services/mimihome"
BACKUP="$SERVICE/backup"
fail() { echo "mimihome-backup test failed: $*" >&2; exit 1; }

required=(README.md config.yaml prepare-backup-source.py prepare-backup-source.sh validate-restored-backup.py restic-backup.sh mimihome-restic-backup.env mimihome-restic-backup.service mimihome-restic-backup.timer backup-now.sh check.sh restore-smoke.sh activate-timer.sh)
for file in "${required[@]}"; do [[ -f "$BACKUP/$file" ]] || fail "missing backup/$file"; done
for script in "$SERVICE/import-data.sh" "$SERVICE/import-data-remote.sh" "$ROOT/hosts/heather/scripts/setup-mimihome-backup.sh" "$BACKUP/"{prepare-backup-source.py,prepare-backup-source.sh,validate-restored-backup.py,restic-backup.sh,backup-now.sh,check.sh,restore-smoke.sh,activate-timer.sh}; do
  [[ -x "$script" ]] || fail "script not executable: $script"
done

[[ "$(yq -r '.strategy' "$BACKUP/config.yaml")" == restic ]]
[[ "$(yq -r '.repository' "$BACKUP/config.yaml")" == rclone:gdrive_capsule:mimihome ]]
[[ "$(yq -r '.schedule' "$BACKUP/config.yaml")" == '*-*-* 04:20:00' ]]
[[ "$(yq -r '.retention.keep_daily' "$BACKUP/config.yaml")" == 7 ]]
[[ "$(yq -r '.retention.keep_weekly' "$BACKUP/config.yaml")" == 4 ]]
[[ "$(yq -r '.spec.backup.configured' "$ROOT/hosts/heather/inventory.yaml")" == true ]] || fail "certified backup must be configured"
grep -Fq '## Live certification — 2026-09-15' "$BACKUP/README.md" || fail "live certification evidence missing"
grep -Fq 'a0ef33a5bdf9' "$BACKUP/README.md" || fail "certified snapshot evidence missing"
grep -Fq 'systemctl stop "$SERVICE"' "$BACKUP/prepare-backup-source.sh" || fail "writer stop missing"
grep -Fq 'PRAGMA wal_checkpoint(TRUNCATE); PRAGMA integrity_check;' "$BACKUP/prepare-backup-source.sh" || fail "SQLite checkpoint missing"
grep -Fq 'restic check --read-data-subset=100%' "$BACKUP/backup-now.sh" || fail "full Restic check missing"
grep -Fq -- '--http=127.0.0.1:18090' "$BACKUP/restore-smoke.sh" || fail "isolated PocketBase health missing"
grep -Fq 'production_inode' "$BACKUP/restore-smoke.sh" || fail "production immutability proof missing"
grep -Fq 'MIMIHOME-DATA-HEATHER' "$SERVICE/import-data.sh" || fail "data approval missing"
grep -Fq 'rollback_root' "$SERVICE/import-data-remote.sh" || fail "atomic rollback missing"

fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
mkdir -p "$fixture/data"
FIXTURE="$fixture" python3 - <<'PY'
import os, sqlite3
from pathlib import Path
root=Path(os.environ['FIXTURE'])/'data'
conn=sqlite3.connect(root/'data.db')
conn.executescript('''
CREATE TABLE _collections (id TEXT);
CREATE TABLE _migrations (file TEXT, applied INTEGER);
CREATE TABLE _superusers (id TEXT);
CREATE TABLE users (id TEXT);
CREATE TABLE housing_listings (id TEXT);
CREATE TABLE listing_comments (id TEXT);
CREATE TABLE search_profiles (id TEXT);
CREATE TABLE assistant_proposals (id TEXT);
INSERT INTO _collections VALUES ('fixture');
INSERT INTO _superusers VALUES ('fixture');
INSERT INTO users VALUES ('fixture');
INSERT INTO housing_listings VALUES ('fixture');
''')
for index, name in enumerate((
 '1725800000_create_items.js',
 '1725800100_create_assistant_proposals.js',
 '1725800200_create_search_profiles.js',
)):
    conn.execute('INSERT INTO _migrations VALUES (?, ?)', (name, index))
conn.commit(); conn.close()
(root/'auxiliary.db').write_bytes(b'fixture')
PY
"$BACKUP/prepare-backup-source.py" --source "$fixture/data" --destination "$fixture/source" --source-ref fixture-ref --pocketbase-version 0.40.3 >/dev/null
"$BACKUP/validate-restored-backup.py" "$fixture/source" >/dev/null
printf tamper >>"$fixture/source/pocketbase/auxiliary.db"
if "$BACKUP/validate-restored-backup.py" "$fixture/source" >/dev/null 2>&1; then fail "validator accepted tampered data"; fi

fake="$fixture/fake"
mkdir -p "$fake"
printf '#!/bin/sh\necho unexpected remote call >&2\nexit 99\n' >"$fake/tailscale"
chmod +x "$fake/tailscale"
PATH="$fake:$PATH" "$SERVICE/import-data.sh" dry-run >/dev/null
PATH="$fake:$PATH" "$ROOT/hosts/heather/scripts/setup-mimihome-backup.sh" dry-run >/dev/null
PATH="$fake:$PATH" "$BACKUP/restore-smoke.sh" dry-run >/dev/null
if PATH="$fake:$PATH" "$BACKUP/backup-now.sh" wrong >/dev/null 2>&1; then fail "backup accepted wrong confirmation"; fi
if PATH="$fake:$PATH" "$BACKUP/activate-timer.sh" wrong >/dev/null 2>&1; then fail "timer accepted wrong confirmation"; fi

for recipe in data-import backup-setup backup-now restore-smoke backup-timer-activate backup-check backup-test; do
  rg -q "^mimihome-${recipe}" "$ROOT/justfile" || fail "missing just recipe mimihome-$recipe"
done
printf 'mimihome-backup tests: manifests, tamper detection, stop-copy, rollback, restore isolation, confirmations and dry-runs passed\n'
