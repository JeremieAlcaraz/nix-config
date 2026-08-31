#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"; DIR="$ROOT/hosts/jasmine/services/mimirelation/backup"
for f in config.yaml prepare-backup-source.sh restic-backup.sh mimirelation-restic-backup.conf mimirelation-restic-backup.service mimirelation-restic-backup.timer; do [[ -f "$DIR/$f" ]]; done
[[ "$(yq -r .source "$DIR/config.yaml")" = /var/lib/mimirelation-backup/source ]]
[[ "$(yq -r .repository "$DIR/config.yaml")" = rclone:gdrive_capsule:mimirelation ]]
grep -Fq '/var/lib/mimirelation/pb_data' "$DIR/prepare-backup-source.sh"
grep -Fq 'validate-pocketbase-snapshot.mjs' "$ROOT/hosts/jasmine/scripts/restore-smoke.sh"
grep -Fq '/var/tmp/mimirelation-restore-smoke' "$ROOT/hosts/jasmine/scripts/restore-smoke.sh"
grep -Fq 'remote snapshot checksum mismatch' "$ROOT/hosts/jasmine/scripts/migrate-data.sh" || grep -Fq 'sha256sum -c' "$ROOT/hosts/jasmine/scripts/migrate-data.sh"
grep -Fq 'rollback=1' "$ROOT/hosts/jasmine/scripts/migrate-data.sh"
"$ROOT/hosts/jasmine/scripts/setup-backup.sh" dry-run | grep -Fq 'no SSH'
"$ROOT/hosts/jasmine/scripts/restore-smoke.sh" dry-run | grep -Fq '/var/tmp'
echo 'Jasmine backup contract tests passed'
