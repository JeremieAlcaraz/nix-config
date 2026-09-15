#!/usr/bin/env bash
# shellcheck disable=SC2016 # Single-quoted programs are evaluated intentionally on Heather.
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
APP_SOURCE="${MIMIHOME_SOURCE:-$HOME/Downloads/mimihome}"
DATA_SOURCE="${MIMIHOME_DATA_SOURCE:-$APP_SOURCE/pb_data}"
BACKUP_DIR="$ROOT/hosts/heather/services/mimihome/backup"
STATE_ROOT="${MIMIHOME_IMPORT_STATE_ROOT:-$HOME/.local/state/infra/mimihome-data-import}"
HOST="${HEATHER_TAILSCALE_TARGET:-root@heather}"

case "$MODE" in
  dry-run)
    cat <<EOF
Heather Mimihome data import plan
  source:       $DATA_SOURCE (authoritative local PocketBase data)
  snapshot:     $STATE_ROOT/<timestamp>/source.tar.gz + SHA-256
  destination:  /var/lib/mimihome/pocketbase
  rollback:     /var/lib/mimihome/import-rollbacks/<timestamp>/pocketbase
  service:      stopped only for atomic promotion; restarted by trap on failure
  validation:   file checksums, SQLite integrity, counts and 3 application migrations

No writer, source data, Heather data, service, backup or timer is changed in dry-run.
EOF
    exit 0 ;;
  apply) ;;
  *) echo "usage: $0 [dry-run|apply] [MIMIHOME-DATA-HEATHER]" >&2; exit 2 ;;
esac
[[ "$CONFIRMATION" == MIMIHOME-DATA-HEATHER ]] || { echo "exact confirmation required: MIMIHOME-DATA-HEATHER" >&2; exit 2; }
[[ -s "$DATA_SOURCE/data.db" ]] || { echo "missing source PocketBase data.db" >&2; exit 1; }
for command in lsof sqlite3 python3 tar shasum tailscale git; do command -v "$command" >/dev/null || { echo "missing command: $command" >&2; exit 1; }; done
[[ -z "$(lsof -t +D "$DATA_SOURCE" 2>/dev/null || true)" ]] || { echo "source PocketBase files are open; stop the local writer" >&2; exit 1; }

integrity="$(sqlite3 "$DATA_SOURCE/data.db" 'PRAGMA wal_checkpoint(TRUNCATE); PRAGMA integrity_check;' | tail -n1)"
[[ "$integrity" == ok ]] || { echo "source PocketBase integrity check failed" >&2; exit 1; }
stamp="$(date -u +%Y%m%dT%H%M%SZ)"
state="$STATE_ROOT/$stamp"
mkdir -p "$state"
chmod 0700 "$STATE_ROOT" "$state"
source_ref="$(git -C "$APP_SOURCE" rev-parse HEAD)"
# shellcheck disable=SC1091
source "$ROOT/hosts/heather/services/mimihome/runtime-versions.conf"
"$BACKUP_DIR/prepare-backup-source.py" --source "$DATA_SOURCE" --destination "$state/source" --source-ref "$source_ref" --pocketbase-version "$POCKETBASE_VERSION" >"$state/source-facts.json"
"$BACKUP_DIR/validate-restored-backup.py" "$state/source" >/dev/null
archive="$state/source.tar.gz"
COPYFILE_DISABLE=1 tar -C "$state" -czf "$archive.tmp" source
chmod 0600 "$archive.tmp"
mv "$archive.tmp" "$archive"
(cd "$state" && shasum -a 256 "$(basename "$archive")") >"$archive.sha256"
chmod 0600 "$archive.sha256" "$state/source-facts.json"
rm -rf "$state/source"

bundle="$(mktemp -d)"
trap 'rm -rf "$bundle"' EXIT
chmod 0700 "$bundle"
cp "$archive" "$archive.sha256" "$BACKUP_DIR/validate-restored-backup.py" "$ROOT/hosts/heather/services/mimihome/import-data-remote.sh" "$bundle/"
chmod 0600 "$bundle/source.tar.gz" "$bundle/source.tar.gz.sha256"
chmod 0755 "$bundle/validate-restored-backup.py" "$bundle/import-data-remote.sh"

tar -C "$bundle" -czf - . | tailscale ssh "$HOST" \
  "set -euo pipefail; stage=\$(mktemp -d /var/tmp/mimihome-data-import.XXXXXX); trap 'rm -rf \"\$stage\"' EXIT; tar -xzf - -C \"\$stage\"; \"\$stage/import-data-remote.sh\" \"\$stage\" '$stamp'; trap - EXIT"

trap - EXIT
rm -rf "$bundle"
printf 'Checksummed source snapshot retained at %s\n' "$archive"
