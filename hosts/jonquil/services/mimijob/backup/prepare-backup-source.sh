#!/usr/bin/env bash
set -euo pipefail

SERVICE=mimijob.service
DATA_DIR=/var/lib/mimijob/pocketbase
DESTINATION=/var/lib/mimijob-backup/source
PREPARE=/usr/local/libexec/mimijob-prepare-backup-source.py
RUNTIME_VERSIONS=/opt/infra/mimijob/runtime-versions.conf
SOURCE=/srv/mimijob/repo

[[ -x "$PREPARE" ]] || { echo "missing backup source preparation helper" >&2; exit 1; }
[[ -s "$DATA_DIR/data.db" ]] || { echo "missing PocketBase data.db" >&2; exit 1; }
[[ -r "$RUNTIME_VERSIONS" ]] || { echo "missing runtime versions" >&2; exit 1; }
[[ -s "$SOURCE/package.json" && -s "$SOURCE/pnpm-lock.yaml" ]] || { echo "missing mirrored source identity" >&2; exit 1; }
systemctl is-active --quiet "$SERVICE" || { echo "Mimijob service is not active" >&2; exit 1; }
/opt/infra/mimijob/check-initial-data.sh
# shellcheck disable=SC1090
source "$RUNTIME_VERSIONS"

restart_required=0
restart_service() {
  if [[ "$restart_required" == 1 ]]; then
    systemctl start "$SERVICE" || true
  fi
}
trap restart_service EXIT

systemctl stop "$SERVICE"
restart_required=1
if pgrep -u mimijob -f 'pocketbase serve' >/dev/null; then
  echo "PocketBase writer remained active after service stop" >&2
  exit 1
fi
integrity="$(sqlite3 "$DATA_DIR/data.db" 'PRAGMA wal_checkpoint(TRUNCATE); PRAGMA integrity_check;' | tail -n1)"
[[ "$integrity" == ok ]] || { echo "live PocketBase database failed integrity_check" >&2; exit 1; }

"$PREPARE" \
  --source "$DATA_DIR" \
  --destination "$DESTINATION" \
  --source-ref "sha256:$(sha256sum "$SOURCE/package.json" "$SOURCE/pnpm-lock.yaml" | sha256sum | awk '{print $1}')" \
  --pocketbase-version "$POCKETBASE_VERSION"

systemctl start "$SERVICE"
restart_required=0
healthy=0
for _ in $(seq 1 90); do
  if /opt/infra/mimijob/check-runtime.sh >/dev/null 2>&1; then
    healthy=1
    break
  fi
  sleep 1
done
[[ "$healthy" == 1 ]] || { echo "Mimijob did not become healthy after backup staging" >&2; exit 1; }
/opt/infra/mimijob/check-initial-data.sh
trap - EXIT
