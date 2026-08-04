#!/usr/bin/env bash
set -euo pipefail

HOST="${MIMIFIT_HOST:-anemone}"

tailscale ssh "root@$HOST" 'set -euo pipefail
printf "%s\n" "--- service status ---"
systemctl status mimifit-assistant.service --no-pager || true
printf "%s\n" "--- redacted journal ---"
journalctl -u mimifit-assistant.service -n 80 --no-pager | sed -E "s/sk-[A-Za-z0-9_-]{20,}/[REDACTED]/g"
printf "%s\n" "--- release ---"
printf "current="
readlink -f /opt/mimifit-assistant/current 2>/dev/null || true
ls -ld /opt/mimifit-assistant/current /opt/mimifit-assistant/current/app /opt/mimifit-assistant/releases/* 2>/dev/null || true
namei -l /opt/mimifit-assistant/current/app 2>/dev/null || true
find /opt/mimifit-assistant/releases -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null || true
printf "%s\n" "--- unit verification ---"
systemd-analyze verify /etc/systemd/system/mimifit-assistant.service 2>&1 || true
printf "%s\n" "--- PocketBase isolation ---"
systemctl is-active mimifit-pocketbase.service
curl -fsS http://127.0.0.1:8090/api/health
'
