#!/usr/bin/env bash
set -euo pipefail

CONFIRMATION="${1:-}"
MIGRATION="1788090000_add_timeline_reminders.js"
EXPECTED_SHA256="867b9371894e5def1c16cb29daf677ef214145e52af1cb3ac4fe94a1def1415a"
[[ "$CONFIRMATION" == "migrate:$MIGRATION" ]] || { echo "exact confirmation required: migrate:$MIGRATION" >&2; exit 2; }

tailscale ssh root@heather "set -euo pipefail
  source=/srv/mimihome/repo
  migration=\"\$source/pb_migrations/$MIGRATION\"
  [[ -f \"\$source/scripts/pocketbase-migrate.sh\" ]] || { echo 'missing mirrored migration runner' >&2; exit 1; }
  [[ -f \"\$migration\" ]] || { echo 'missing mirrored reminder migration' >&2; exit 1; }
  actual=\$(sha256sum \"\$migration\" | awk '{print \$1}')
  [[ \"\$actual\" == '$EXPECTED_SHA256' ]] || { echo \"migration checksum mismatch: \$actual\" >&2; exit 1; }
  systemctl is-active --quiet mimihome.service || { echo 'mimihome.service is not active' >&2; exit 1; }
  systemctl stop mimihome.service
  restart_on_exit() { systemctl start mimihome.service || true; }
  trap restart_on_exit EXIT
  install -d -o root -g root -m 0700 /var/lib/mimihome/migration-snapshots
  ! pgrep -f '/opt/infra/mimihome/bin/pocketbase serve' >/dev/null
  ! ss -ltnH '( sport = :8090 )' | grep -q .
  stamp=reminder-timeline-\$(date -u +%Y%m%dT%H%M%SZ)
  archive=/var/lib/mimihome/migration-snapshots/mimihome-pocketbase-\$stamp.tar.gz
  tar -C /var/lib/mimihome -czf \"\$archive.tmp\" pocketbase
  chmod 0600 \"\$archive.tmp\"
  mv \"\$archive.tmp\" \"\$archive\"
  (cd \"\$(dirname \"\$archive\")\" && sha256sum \"\$(basename \"\$archive\")\") >\"\$archive.sha256\"
  chmod 0600 \"\$archive.sha256\"
  printf 'snapshot: %s\\n' \"\$archive\"
  env \
    PATH=/opt/infra/mimihome/node/bin:/usr/local/bin:/usr/bin:/bin \
    MIMIHOME_RUNTIME_MODE=server \
    MIMIHOME_MIGRATION_APPROVED=1 \
    MIMIHOME_POCKETBASE_BIN=/opt/infra/mimihome/bin/pocketbase \
    MIMIHOME_PB_DATA_DIR=/var/lib/mimihome/pocketbase \
    MIMIHOME_PB_MIGRATIONS_DIR=\"\$source/pb_migrations\" \
    bash \"\$source/scripts/pocketbase-migrate.sh\"
  python3 - <<'PY'
import sqlite3
path='/var/lib/mimihome/pocketbase/data.db'
connection=sqlite3.connect(f'file:{path}?mode=ro', uri=True)
assert connection.execute('PRAGMA integrity_check').fetchone()[0] == 'ok'
columns={row[1] for row in connection.execute('PRAGMA table_info(listing_comments)')}
assert {'dueAt','sourceExpression','externalId','reminderStatus'} <= columns, columns
indexes={row[1] for row in connection.execute('PRAGMA index_list(listing_comments)')}
assert 'idx_listing_comments_external_reminder' in indexes, indexes
connection.close()
PY
  systemctl start mimihome.service
  trap - EXIT
  for _ in \$(seq 1 45); do
    if curl -fsS --max-time 2 http://127.0.0.1:8090/api/health >/dev/null 2>&1 \
      && curl -fsS --max-time 2 http://127.0.0.1:8091/health >/dev/null 2>&1 \
      && curl -fsS --max-time 2 http://127.0.0.1:5173/ >/dev/null 2>&1; then
      echo 'Mimihome reminder timeline migration applied; runtime healthy'
      exit 0
    fi
    sleep 2
  done
  journalctl -u mimihome.service -n 120 --no-pager >&2
  exit 1"
