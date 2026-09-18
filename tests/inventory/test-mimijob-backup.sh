#!/usr/bin/env bash
# shellcheck disable=SC2016 # Literal shell contracts are asserted below.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICE="$ROOT/hosts/jonquil/services/mimijob"
BACKUP="$SERVICE/backup"
fail() { echo "mimijob-backup test failed: $*" >&2; exit 1; }

required=(README.md config.yaml prepare-backup-source.py prepare-backup-source.sh validate-restored-backup.py restic-backup.sh mimijob-restic-backup.env mimijob-restic-backup.service mimijob-restic-backup.timer backup-now.sh check.sh restore-smoke.sh activate-timer.sh)
for file in "${required[@]}"; do [[ -f "$BACKUP/$file" ]] || fail "missing backup/$file"; done
for script in "$ROOT/hosts/jonquil/scripts/setup-mimijob-backup.sh" "$BACKUP/"{prepare-backup-source.py,prepare-backup-source.sh,validate-restored-backup.py,restic-backup.sh,backup-now.sh,check.sh,restore-smoke.sh,activate-timer.sh}; do
  [[ -x "$script" ]] || fail "script not executable: $script"
done

[[ "$(yq -r '.strategy' "$BACKUP/config.yaml")" == restic ]]
[[ "$(yq -r '.live_data' "$BACKUP/config.yaml")" == /var/lib/mimijob/pocketbase ]]
[[ "$(yq -r '.source' "$BACKUP/config.yaml")" == /var/lib/mimijob-backup/source ]]
[[ "$(yq -r '.repository' "$BACKUP/config.yaml")" == rclone:gdrive_capsule:mimijob ]]
[[ "$(yq -r '.schedule' "$BACKUP/config.yaml")" == '*-*-* 04:40:00' ]]
[[ "$(yq -r '.retention.keep_daily' "$BACKUP/config.yaml")" == 7 ]]
[[ "$(yq -r '.retention.keep_weekly' "$BACKUP/config.yaml")" == 4 ]]
[[ "$(yq -r '.spec.backup.required' "$ROOT/hosts/jonquil/inventory.yaml")" == true ]]
[[ "$(yq -r '.spec.backup.configured' "$ROOT/hosts/jonquil/inventory.yaml")" == true ]] || fail "certified backup must be configured after backup and restore proof"
[[ "$(yq -r '.spec.backup.source' "$ROOT/hosts/jonquil/inventory.yaml")" == services/mimijob/backup/config.yaml ]]

matches=0
while IFS= read -r config; do
  [[ "$config" == "$BACKUP/config.yaml" ]] && continue
  [[ "$(yq -r '.schedule // ""' "$config")" == '*-*-* 04:40:00' ]] && matches=$((matches + 1))
done < <(find "$ROOT/hosts" -path '*/backup/config.yaml' -type f)
[[ "$matches" == 0 ]] || fail "04:40 UTC backup schedule collides with another workload"

grep -Fq 'systemctl stop "$SERVICE"' "$BACKUP/prepare-backup-source.sh" || fail "writer stop missing"
grep -Fq 'PRAGMA wal_checkpoint(TRUNCATE); PRAGMA integrity_check;' "$BACKUP/prepare-backup-source.sh" || fail "SQLite checkpoint missing"
grep -Fq '/opt/infra/mimijob/check-initial-data.sh' "$BACKUP/prepare-backup-source.sh" || fail "canonical data guard missing"
grep -Fq 'restic check --read-data-subset=100%' "$BACKUP/backup-now.sh" || fail "full Restic check missing"
grep -Fq -- '--keep-daily "$KEEP_DAILY" --keep-weekly "$KEEP_WEEKLY" --dry-run' "$BACKUP/backup-now.sh" || fail "retention dry-run missing"
grep -Fq -- '--http=127.0.0.1:18092' "$BACKUP/restore-smoke.sh" || fail "isolated PocketBase listener missing"
grep -Fq "sport = :8092" "$BACKUP/restore-smoke.sh" || fail "production PocketBase listener proof missing"
grep -Fq 'production_inode' "$BACKUP/restore-smoke.sh" || fail "production inode proof missing"
grep -Fq -- '--migrationsDir="$restore_root/empty-migrations"' "$BACKUP/restore-smoke.sh" || fail "empty restore migrations missing"
grep -Fq -- '--automigrate=false' "$BACKUP/restore-smoke.sh" || fail "restore automigrate guard missing"
grep -Fq 'rm -rf "$restore_root"' "$BACKUP/restore-smoke.sh" || fail "plaintext cleanup missing"
grep -Fq 'restore-smoke-success.json' "$BACKUP/activate-timer.sh" || fail "timer restore-proof gate missing"
grep -Fq 'snapshot chiffré : `5d683c5e7dac`' "$BACKUP/README.md" || fail "certified snapshot evidence missing"
grep -Fq 'Le timer est actif' "$BACKUP/README.md" || fail "active timer certification missing"
if rg -n '(op://|BEGIN PRIVATE KEY|password\s*[:=]\s*[^/$<{])' "$BACKUP" "$ROOT/hosts/jonquil/secrets" >/dev/null; then
  fail "backup declaration contains a secret or durable item reference"
fi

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
CREATE TABLE job_posts (id TEXT);
CREATE TABLE profile_settings (id TEXT);
CREATE TABLE application_profiles (id TEXT);
CREATE TABLE job_fit_assessments (id TEXT);
CREATE TABLE assistant_proposals (id TEXT);
INSERT INTO _collections VALUES ('fixture');
INSERT INTO _superusers VALUES ('fixture');
INSERT INTO users VALUES ('fixture');
INSERT INTO job_posts VALUES ('fixture');
INSERT INTO profile_settings VALUES ('fixture');
INSERT INTO application_profiles VALUES ('fixture');
INSERT INTO job_fit_assessments VALUES ('fixture');
''')
for index, name in enumerate((
 '1725800000_create_items.js',
 '1725800100_create_assistant_proposals.js',
 '1725800200_create_job_posts.js',
 '1725800300_create_profile_settings.js',
 '1725800400_add_job_post_source_text.js',
 '1725800500_create_application_profiles.js',
 '1725800600_create_job_fit_assessments.js',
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
PATH="$fake:$PATH" "$ROOT/hosts/jonquil/scripts/setup-mimijob-backup.sh" dry-run >/dev/null
PATH="$fake:$PATH" "$BACKUP/restore-smoke.sh" dry-run >/dev/null
if PATH="$fake:$PATH" "$ROOT/hosts/jonquil/scripts/setup-mimijob-backup.sh" apply WRONG >/dev/null 2>&1; then fail "setup accepted wrong confirmation"; fi
if PATH="$fake:$PATH" "$BACKUP/backup-now.sh" WRONG >/dev/null 2>&1; then fail "backup accepted wrong confirmation"; fi
if PATH="$fake:$PATH" "$BACKUP/activate-timer.sh" WRONG >/dev/null 2>&1; then fail "timer accepted wrong confirmation"; fi

for recipe in backup-setup backup-now restore-smoke backup-timer-activate backup-check backup-test; do
  rg -q "^mimijob-${recipe}" "$ROOT/justfile" || fail "missing just recipe mimijob-$recipe"
done
shellcheck "$ROOT/hosts/jonquil/scripts/setup-mimijob-backup.sh" "$BACKUP"/*.sh
python3 - "$BACKUP/prepare-backup-source.py" "$BACKUP/validate-restored-backup.py" <<'PY'
import ast, pathlib, sys
for name in sys.argv[1:]: ast.parse(pathlib.Path(name).read_text(), filename=name)
PY
printf 'mimijob-backup tests: config, schedule, manifests, tamper detection, coherent staging, restore isolation, approval gates and dry-runs passed\n'
