#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in dry-run) echo 'DRY RUN: restore the latest encrypted Mimibook snapshot into a temporary directory, validate SQLite, restart Mimibook, run host-check, then delete restored data. Production state is never replaced.'; exit 0;; apply) ;; *) echo "usage: $0 [dry-run|apply] [buttercup]" >&2; exit 2;; esac
[[ "$CONFIRMATION" = buttercup ]] || { echo "apply requires exact confirmation: $0 apply buttercup" >&2; exit 2; }
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
tailscale ssh root@buttercup 'bash -s' <<'REMOTE'
set -euo pipefail
source /etc/mimibook/mimibook-restic-backup.conf
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG
systemctl is-active --quiet mimibook.service
root="$(mktemp -d /var/tmp/mimibook-restore-smoke.XXXXXX)"
cleanup(){ rm -rf "$root"; }
trap cleanup EXIT
snapshot="$(restic snapshots --latest 1 --host buttercup --tag mimibook --json | jq -er '.[0].id')"
restic restore "$snapshot" --target "$root"
/usr/local/libexec/mimibook-validate-restored-backup "$root/var/lib/mimibook-backup/source"
systemctl restart mimibook.service
for _ in $(seq 1 30); do
  if systemctl is-active --quiet mimibook.service && curl -fsS --max-time 2 http://127.0.0.1:8765/__review/inputs?pageCount=1 2>/dev/null | jq -e '.data.source.gitCommit' >/dev/null 2>&1; then
    break
  fi
  sleep 1
done
systemctl is-active --quiet mimibook.service
curl -fsS --max-time 10 http://127.0.0.1:8765/__review/inputs?pageCount=1 | jq -e '.data.source.gitCommit' >/dev/null
printf 'restore smoke OK snapshot=%s\n' "${snapshot:0:12}"
REMOTE
"$ROOT/hosts/buttercup/scripts/check.sh"
