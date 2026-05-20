#!/usr/bin/env bash
set -euo pipefail

TS_IP="${CAMELLIA_TS_IP:-192.0.2.20}"
SSH_NAME="${CAMELLIA_SSH_NAME:-camellia}"
BASE_URL="${CAMELLIA_BASE_URL:-https://admin.jeremiealcaraz.com}"

log() { printf '[camellia-check] %s\n' "$*"; }
http_code() { curl -sS -o /tmp/camellia-check-body -w '%{http_code}' --max-time 12 "$1"; }

log "checking Tailscale SSH via IP ${TS_IP}"
tailscale ssh "root@${TS_IP}" 'hostname; whoami; systemctl is-active tailscaled; systemctl is-active caddy; systemctl --failed --no-pager' >/tmp/camellia-ssh-check.out
cat /tmp/camellia-ssh-check.out

log "checking Tailscale SSH via name ${SSH_NAME} (best effort)"
tailscale ssh "root@${SSH_NAME}" 'hostname; whoami' || log "name-based SSH not converged; IP SSH is healthy"

log "checking ${BASE_URL}/"
code="$(http_code "${BASE_URL}/")"
[ "$code" = "200" ] || { cat /tmp/camellia-check-body >&2; echo "expected / -> 200, got $code" >&2; exit 1; }

log "checking ${BASE_URL}/api/health"
code="$(http_code "${BASE_URL}/api/health")"
[ "$code" = "200" ] || { cat /tmp/camellia-check-body >&2; echo "expected /api/health -> 200, got $code" >&2; exit 1; }

log "checking ${BASE_URL}/api/me/wallet returns auth failure, not proxy failure"
code="$(http_code "${BASE_URL}/api/me/wallet")"
[ "$code" = "401" ] || { cat /tmp/camellia-check-body >&2; echo "expected /api/me/wallet -> 401, got $code" >&2; exit 1; }

log "OK"
