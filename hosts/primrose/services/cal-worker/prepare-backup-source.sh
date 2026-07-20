#!/usr/bin/env bash
set -euo pipefail

STATE=/var/lib/cal-worker/cal-worker.sqlite3
DEST=/opt/daisy-apps/cal-worker/backup-source

[[ -f "${STATE}" ]] || { echo "missing SQLite state ${STATE}" >&2; exit 1; }
install -d -m 0750 -o cal-worker -g cal-worker "${DEST}"
tmp="${DEST}/cal-worker.sqlite3.tmp"
rm -f "${tmp}"
runuser -u cal-worker -- sqlite3 "${STATE}" ".backup '${tmp}'"
chown cal-worker:cal-worker "${tmp}"
chmod 0640 "${tmp}"
mv -f "${tmp}" "${DEST}/cal-worker.sqlite3"
sqlite3 "${DEST}/cal-worker.sqlite3" 'PRAGMA quick_check;' | grep -qx ok
echo "OK: consistent cal-worker SQLite backup source prepared"
