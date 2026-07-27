#!/usr/bin/env bash
set -euo pipefail

SERVICE="mimifit-pocketbase.service"
DATA_DIR="/var/lib/mimifit/pb_data"
DESTINATION="/var/lib/mimifit-backup/source"
RELEASE="$(readlink -f /opt/mimifit/current)"
PREPARE="/usr/local/libexec/mimifit-prepare-backup-source.py"

[[ "$RELEASE" == /opt/mimifit/releases/* ]] || { echo "invalid active MimiFit release" >&2; exit 1; }
[[ -x "$PREPARE" ]] || { echo "missing backup source preparation helper" >&2; exit 1; }
[[ -s "$DATA_DIR/data.db" ]] || { echo "missing PocketBase data.db" >&2; exit 1; }
systemctl is-active --quiet "$SERVICE" || { echo "PocketBase service is not active" >&2; exit 1; }

restart_required=0
restart_service() {
  if [[ "$restart_required" = 1 ]]; then
    systemctl start "$SERVICE" || true
  fi
}
trap restart_service EXIT

systemctl stop "$SERVICE"
restart_required=1

integrity="$(sqlite3 "$DATA_DIR/data.db" 'PRAGMA wal_checkpoint(TRUNCATE); PRAGMA integrity_check;' | tail -n1)"
[[ "$integrity" = ok ]] || { echo "live PocketBase database failed integrity_check" >&2; exit 1; }

"$PREPARE" --source "$DATA_DIR" --destination "$DESTINATION" --release "$RELEASE"

systemctl start "$SERVICE"
restart_required=0
systemctl is-active --quiet "$SERVICE"
healthy=0
for _ in $(seq 1 60); do
  if curl -fsS --max-time 2 http://127.0.0.1:8090/api/health >/dev/null 2>&1; then
    healthy=1
    break
  fi
  sleep 0.5
done
[[ "$healthy" = 1 ]] || { echo "PocketBase did not become healthy after backup staging" >&2; exit 1; }
trap - EXIT
