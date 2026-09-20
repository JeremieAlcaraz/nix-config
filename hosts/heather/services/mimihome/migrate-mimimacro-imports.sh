#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
CONFIRM="MIMIHOME-MIMIMACRO-MIGRATIONS-HEATHER"
CLIENT_MIGRATION="1790100000_create_mimimacro_clients.js"
CLIENT_SHA256="1cdbf34a978d2ed59f622ba054be27092abaa9c652180a5b3f8995831c485276"
IMPORT_MIGRATION="1790100100_create_listing_imports.js"
IMPORT_SHA256="7e7cdc4179ff7d1368a3131f44815eeb4a704ad8612aee36d2fabb4fb1be6b67"

case "$MODE" in
  dry-run)
    cat <<EOF
Mimihome MimiMacro PocketBase migration plan
  host:        heather
  service:     mimihome.service
  migrations:  $CLIENT_MIGRATION
               $IMPORT_MIGRATION
  safety:      stop writer, snapshot and checksum data, verify migration checksums,
               apply pending migrations explicitly, validate SQLite, restart and healthcheck
  confirmation: $CONFIRM
EOF
    exit 0
    ;;
  apply)
    [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "exact confirmation required: $CONFIRM" >&2; exit 2; }
    ;;
  *)
    echo "usage: $0 [dry-run|apply] [confirmation]" >&2
    exit 2
    ;;
esac

tailscale ssh root@heather "set -euo pipefail
  source=/srv/mimihome/repo
  client_migration=\"\$source/pb_migrations/$CLIENT_MIGRATION\"
  import_migration=\"\$source/pb_migrations/$IMPORT_MIGRATION\"
  runner=\"\$source/scripts/pocketbase-migrate.sh\"
  [[ -f \"\$runner\" ]] || { echo 'missing mirrored migration runner' >&2; exit 1; }
  [[ -f \"\$client_migration\" && -f \"\$import_migration\" ]] || { echo 'missing mirrored MimiMacro migrations' >&2; exit 1; }
  [[ \"\$(sha256sum \"\$client_migration\" | awk '{print \$1}')\" == '$CLIENT_SHA256' ]] || { echo 'MimiMacro client migration checksum mismatch' >&2; exit 1; }
  [[ \"\$(sha256sum \"\$import_migration\" | awk '{print \$1}')\" == '$IMPORT_SHA256' ]] || { echo 'listing import migration checksum mismatch' >&2; exit 1; }
  systemctl is-active --quiet mimihome.service || { echo 'mimihome.service is not active' >&2; exit 1; }

  systemctl stop mimihome.service
  restart_on_exit() { systemctl start mimihome.service || true; }
  trap restart_on_exit EXIT
  install -d -o root -g root -m 0700 /var/lib/mimihome/migration-snapshots
  ! pgrep -f '/opt/infra/mimihome/bin/pocketbase serve' >/dev/null
  ! ss -ltnH '( sport = :8090 )' | grep -q .

  stamp=mimimacro-imports-\$(date -u +%Y%m%dT%H%M%SZ)
  archive=/var/lib/mimihome/migration-snapshots/mimihome-pocketbase-\$stamp.tar.gz
  tar -C /var/lib/mimihome -czf \"\$archive.tmp\" pocketbase
  chmod 0600 \"\$archive.tmp\"
  mv \"\$archive.tmp\" \"\$archive\"
  (cd \"\$(dirname \"\$archive\")\" && sha256sum \"\$(basename \"\$archive\")\") >\"\$archive.sha256\"
  chmod 0600 \"\$archive.sha256\"
  printf 'snapshot: %s\\n' \"\$archive\"

  env \\
    PATH=/opt/infra/mimihome/node/bin:/usr/local/bin:/usr/bin:/bin \\
    MIMIHOME_RUNTIME_MODE=server \\
    MIMIHOME_MIGRATION_APPROVED=1 \\
    MIMIHOME_POCKETBASE_BIN=/opt/infra/mimihome/bin/pocketbase \\
    MIMIHOME_PB_DATA_DIR=/var/lib/mimihome/pocketbase \\
    MIMIHOME_PB_MIGRATIONS_DIR=\"\$source/pb_migrations\" \\
    bash \"\$runner\"

  python3 - <<'PY'
import sqlite3
path = '/var/lib/mimihome/pocketbase/data.db'
connection = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
assert connection.execute('PRAGMA integrity_check').fetchone()[0] == 'ok'
tables = {row[0] for row in connection.execute('SELECT name FROM sqlite_master WHERE type=\"table\"')}
assert {'mimimacro_clients', 'listing_imports'} <= tables, tables
indexes = {row[0] for row in connection.execute('SELECT name FROM sqlite_master WHERE type=\"index\"')}
assert {
    'idx_mimimacro_clients_owner_status',
    'idx_listing_imports_owner_idempotency',
    'idx_listing_imports_owner_status_created',
    'idx_listing_imports_owner_source',
} <= indexes, indexes
connection.close()
PY

  systemctl start mimihome.service
  trap - EXIT
  for _ in \$(seq 1 45); do
    if curl -fsS --max-time 2 http://127.0.0.1:8090/api/health >/dev/null 2>&1 \\
      && curl -fsS --max-time 2 http://127.0.0.1:8091/health >/dev/null 2>&1 \\
      && curl -fsS --max-time 2 -H 'Host: host.tailnet.example' http://127.0.0.1:5173/ >/dev/null 2>&1; then
      echo 'Mimihome MimiMacro migrations applied; runtime healthy'
      exit 0
    fi
    sleep 2
  done
  journalctl -u mimihome.service -n 120 --no-pager >&2
  exit 1"
