#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
backup="$ROOT/hosts/buttercup/services/mimibook/backup"
setup="$ROOT/hosts/buttercup/scripts/setup-backup.sh"
restore="$ROOT/hosts/buttercup/scripts/restore-smoke.sh"
for file in config.yaml mimibook-restic-backup.conf prepare-backup-source.sh restic-backup.sh validate-restored-backup.py mimibook-restic-backup.service mimibook-restic-backup.timer; do [[ -f "$backup/$file" ]] || { echo "missing $file" >&2; exit 1; }; done
[[ "$(yq -r .source "$backup/config.yaml")" == /var/lib/mimibook-backup/source ]]
[[ "$(yq -r .repository "$backup/config.yaml")" == rclone:gdrive_capsule:mimibook ]]
grep -Fqx 'LIVE_DATA=/var/lib/mimibook' "$backup/mimibook-restic-backup.conf"
grep -Fqx 'HOME=/root' "$backup/mimibook-restic-backup.conf"
grep -Fqx 'EnvironmentFile=/etc/mimibook/mimibook-restic-backup.conf' "$backup/mimibook-restic-backup.service"
grep -Fq 'mimibook.service' "$backup/prepare-backup-source.sh"
grep -Fq 'mimibook-workspace-controller.service' "$backup/prepare-backup-source.sh"
grep -Fq '/srv/mimibook/workspaces' "$backup/prepare-backup-source.sh"
grep -Fq '/srv/mimibook/git' "$backup/prepare-backup-source.sh"
grep -Fq '"format":2' "$backup/prepare-backup-source.sh"
grep -Fq 'workspace_system' "$backup/validate-restored-backup.py"
grep -Fq 'systemctl restart mimibook.service' "$restore"
grep -Fq 'var/tmp/mimibook-restore-smoke' "$restore"
grep -Fq '/srv/mimibook/repo' "$backup/config.yaml" && { echo 'mirror must stay outside backup scope' >&2; exit 1; }
grep -Fq '/etc/mimibook/workspace-gitea.env' "$backup/prepare-backup-source.sh" && { echo 'workspace credential must stay outside backup source' >&2; exit 1; }
"$setup" dry-run | grep -Fq 'no SSH, secret decryption, package, unit, backup or restore mutation'
"$restore" dry-run | grep -Fq 'Production state is never replaced'
printf 'buttercup backup contract tests passed\n'
