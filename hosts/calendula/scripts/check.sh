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

log "checking HTTP health endpoint ${HEALTH_URL}"
body="$(curl -fsS --max-time 8 "${HEALTH_URL}")"
printf '%s\n' "${body}" | grep -q '"ok"[[:space:]]*:[[:space:]]*true'

log "OK"
