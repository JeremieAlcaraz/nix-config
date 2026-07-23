#!/usr/bin/env bash
set -euo pipefail

CTID="${CALENDULA_CTID:-110}"
TS_IP="${CALENDULA_TS_IP:-192.0.2.20}"
HEALTH_URL="${CALENDULA_HEALTH_URL:-http://${TS_IP}:8787/health}"

log() { printf '[calendula-check] %s\n' "$*"; }

log "checking Proxmox CT ${CTID} on crocus"
ssh crocus "pct status ${CTID} | grep -q 'status: running'"

log "checking reminderd systemd unit"
ssh crocus "pct exec ${CTID} -- systemctl is-active --quiet reminderd"

log "checking port 8787 is listening"
ssh crocus "pct exec ${CTID} -- sh -lc 'ss -ltn | grep -qE \"[:.]8787[[:space:]]\"'"

log "checking SQLite database exists"
ssh crocus "pct exec ${CTID} -- test -f /opt/reminderd/reminders.sqlite"

log "checking backup timer is enabled and active"
ssh crocus "pct exec ${CTID} -- systemctl is-enabled --quiet reminderd-restic-backup.timer"
ssh crocus "pct exec ${CTID} -- systemctl is-active --quiet reminderd-restic-backup.timer"

log "checking latest backup service result"
ssh crocus "pct exec ${CTID} -- sh -lc 'test \"\$(systemctl show reminderd-restic-backup.service -p Result --value)\" = success'"

log "checking staged SQLite backup integrity"
ssh crocus "pct exec ${CTID} -- python3 -c 'import sqlite3; db=sqlite3.connect(\"file:/var/lib/calendula-backup/reminderd/reminders.sqlite?mode=ro\", uri=True); assert db.execute(\"PRAGMA integrity_check\").fetchone()[0] == \"ok\"; db.close()'"

log "checking HTTP health endpoint ${HEALTH_URL}"
body="$(curl -fsS --max-time 8 "${HEALTH_URL}")"
printf '%s\n' "${body}" | grep -q '"ok"[[:space:]]*:[[:space:]]*true'

log "OK"
