#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

"$ROOT/scripts/inventory/check-host-runtime.sh" --host dandelion

ssh -o BatchMode=yes dandelion /run/current-system/sw/bin/bash -s <<'REMOTE'
set -euo pipefail
test "$(hostname -s)" = dandelion
systemctl is-active --quiet gitea.service
systemctl is-active --quiet postgresql.service
systemctl is-active --quiet gitea-restic-backup.timer
systemctl is-active --quiet gitea-restic-prune.timer
systemctl is-active --quiet gitea-restic-check.timer
systemctl is-active --quiet prometheus-node-exporter.service
tailscale serve status --json |
  jq -e '(.TCP["22"] // null) == null
    and .Services["svc:gitea"].TCP["22"].TCPForward == "127.0.0.1:2222"
    and .Services["svc:gitea"].Web["host.tailnet.example:443"].Handlers["/"].Proxy == "http://127.0.0.1:3000"' >/dev/null
REMOTE

echo 'OK dandelion: application, Restic timers, Node Exporter and Tailscale service routing are healthy'
