#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
HOST="${JONQUIL_TAILSCALE_TARGET:-root@jonquil}"
PROFILE="$ROOT/hosts/marigold/services/mimijob-sync/live-mirror.json"
CONTROLLER="$ROOT/ops/mutagen/live-mirror/live-mirror.sh"
command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 127; }

resume_mirror() { "$CONTROLLER" "$PROFILE" resume >/dev/null 2>&1 || true; }
trap resume_mirror EXIT INT TERM

# The canonical runtime must continue serving the last replica while the controller is paused.
"$CONTROLLER" "$PROFILE" pause >/dev/null
tailscale ssh "$HOST" 'test -x /opt/infra/mimijob/check-runtime.sh && /opt/infra/mimijob/check-runtime.sh'
printf 'last_replica_without_controller=passed\n'
"$CONTROLLER" "$PROFILE" resume >/dev/null
"$CONTROLLER" "$PROFILE" flush >/dev/null

tailscale ssh "$HOST" 'bash -s' <<'REMOTE'
set -euo pipefail
check=/opt/infra/mimijob/check-runtime.sh
wait_healthy() {
  local output=/tmp/mimijob-runtime-smoke.log
  for _ in $(seq 1 90); do
    if "$check" >"$output" 2>&1; then rm -f "$output"; return 0; fi
    sleep 1
  done
  cat "$output" >&2
  rm -f "$output"
  return 1
}

"$check"
systemctl restart mimijob.service
wait_healthy
printf 'systemd_supervisor_recovery=passed\n'

web_pid="$(pgrep -u mimijob -f 'node.*vite' | head -1)"
[[ -n "$web_pid" ]]
kill "$web_pid"
wait_healthy
printf 'vite_child_recovery=passed\n'

assistant_pid="$(pgrep -u mimijob -f 'assistant/server.ts' | head -1)"
[[ -n "$assistant_pid" ]]
kill "$assistant_pid"
wait_healthy
printf 'assistant_child_recovery=passed\n'

pocketbase_pid="$(pgrep -u mimijob -f 'pocketbase serve' | head -1)"
[[ -n "$pocketbase_pid" ]]
kill "$pocketbase_pid"
wait_healthy
printf 'pocketbase_child_recovery=passed\n'

systemctl is-active --quiet mimijob.service
printf 'Mimijob supervisor and child recovery smoke passed without running migrations.\n'
REMOTE

resume_mirror
trap - EXIT INT TERM
