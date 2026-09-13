#!/usr/bin/env bash
# shellcheck disable=SC2029 # CTID and expected release values intentionally expand before SSH.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
CTID="${CALENDULA_CTID:-110}"
TS_IP="${CALENDULA_TS_IP:-192.0.2.20}"
HEALTH_URL="${CALENDULA_HEALTH_URL:-http://${TS_IP}:8787/health}"
STABLE_URL="${CALENDULA_STABLE_URL:-https://host.tailnet.example}"
RELEASE_FILE="$ROOT/hosts/calendula/services/mimiremind/release.json"
EXPECTED_COMMIT="$(jq -er '.sourceCommit' "$RELEASE_FILE")"
EXPECTED_BINARY_SHA="$(jq -er '.binarySha256' "$RELEASE_FILE")"

log() { printf '[calendula-check] %s\n' "$*"; }

log "checking Proxmox CT ${CTID} on crocus"
ssh crocus "pct status ${CTID} | grep -q 'status: running'; test \"\$(pct config ${CTID} | awk -F': ' '/^hostname:/{print \$2}')\" = calendula"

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

log "checking stable Tailscale service ${STABLE_URL}/health"
stable_body="$(curl -fsS --max-time 12 "${STABLE_URL}/health")"
printf '%s\n' "${stable_body}" | grep -q '"ok"[[:space:]]*:[[:space:]]*true'

if ssh crocus "pct exec ${CTID} -- test -f /opt/reminderd/deployed-release.json"; then
  log "checking deployed MimiRemind release identity"
  ssh crocus "pct exec ${CTID} -- sh -lc 'test \"\$(python3 -c '\''import json; print(json.load(open(\"/opt/reminderd/deployed-release.json\"))[\"sourceCommit\"])'\'')\" = \"${EXPECTED_COMMIT}\"; echo \"${EXPECTED_BINARY_SHA}  /opt/reminderd/reminderd\" | sha256sum -c - >/dev/null'"

  log "checking SQLite readiness"
  curl -fsS --max-time 8 "${HEALTH_URL%/health}/ready" | grep -q '"ok"[[:space:]]*:[[:space:]]*true'

  log "checking metrics remain authenticated"
  [[ "$(curl -sS -o /dev/null -w '%{http_code}' --max-time 8 "${HEALTH_URL%/health}/metrics")" == 401 ]]

  log "checking automatic Tailscale dashboard identity and security headers"
  dashboard_headers="$(mktemp)"
  dashboard_body="$(mktemp)"
  trap 'rm -f "$dashboard_headers" "$dashboard_body"' EXIT
  [[ "$(curl -sS -D "$dashboard_headers" -o "$dashboard_body" -w '%{http_code}' --max-time 12 "${STABLE_URL}/dashboard")" == 200 ]]
  grep -Fq 'Reminders at a glance' "$dashboard_body"
  grep -Eqi '^content-security-policy:' "$dashboard_headers"
  [[ "$(curl -sS -D "$dashboard_headers" -o "$dashboard_body" -w '%{http_code}' --max-time 8 "${HEALTH_URL%/health}/dashboard/login")" == 200 ]]
  grep -Fq 'operator fallback' "$dashboard_body"
  ! grep -Eq 'MIMIREMIND_API_TOKEN|REMINDERD_API_TOKEN|Bearer ' "$dashboard_body"
  rm -f "$dashboard_headers" "$dashboard_body"
  trap - EXIT
fi

log "OK"
