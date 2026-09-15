#!/usr/bin/env bash
set -euo pipefail

HOST="${HEATHER_TAILSCALE_TARGET:-root@heather}"
command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 127; }

tailscale ssh "$HOST" 'bash -s' <<'REMOTE'
set -euo pipefail
check=/opt/infra/mimihome/check-runtime.sh
wait_healthy() {
  local output=/tmp/mimihome-runtime-smoke.log
  for _ in $(seq 1 60); do
    if "$check" >"$output" 2>&1; then rm -f "$output"; return 0; fi
    sleep 1
  done
  cat "$output" >&2
  rm -f "$output"
  return 1
}

"$check"
systemctl restart mimihome.service
wait_healthy

web_pid="$(pgrep -u mimihome -f 'node.*vite' | head -1)"
[[ -n "$web_pid" ]]
kill "$web_pid"
wait_healthy
printf 'vite_child_recovery=passed\n'

assistant_pid="$(pgrep -u mimihome -f 'tsx.*assistant/server.ts' | head -1)"
[[ -n "$assistant_pid" ]]
kill "$assistant_pid"
wait_healthy
printf 'assistant_child_recovery=passed\n'

pocketbase_pid="$(pgrep -u mimihome -f 'pocketbase serve' | head -1)"
[[ -n "$pocketbase_pid" ]]
kill "$pocketbase_pid"
wait_healthy
printf 'pocketbase_child_recovery=passed\n'

systemctl is-active --quiet mimihome.service
printf 'Mimihome supervisor and child recovery smoke passed without running migrations.\n'
REMOTE
