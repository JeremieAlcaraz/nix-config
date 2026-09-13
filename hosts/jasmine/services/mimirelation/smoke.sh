#!/usr/bin/env bash
set -euo pipefail
HOST=jasmine
# This bounded runtime smoke deliberately restarts only the supervised runtime;
# it never migrates or writes PocketBase data.
tailscale ssh root@"$HOST" 'bash -s' <<'REMOTE'
set -euo pipefail
health() {
  curl -fsS --max-time 5 -H "Host: host.tailnet.example" http://127.0.0.1:5173/api/health | jq -e ".code == 200" >/dev/null
  curl -fsS --max-time 5 http://127.0.0.1:8181/health | jq -e ".ok == true" >/dev/null
}
wait_healthy() { for _ in $(seq 1 45); do health && return 0; sleep 1; done; return 1; }
module_graph() {
  runuser -u mimirelation -- /opt/infra/mimirelation/node/bin/node /srv/mimirelation/repo/scripts/check-vite-module-graph.mjs \
    --base=http://127.0.0.1:5173 --host=host.tailnet.example --concurrency=4 --minimum=20
  runuser -u mimirelation -- /opt/infra/mimirelation/node/bin/node /srv/mimirelation/repo/scripts/check-vite-module-graph.mjs \
    --base=https://host.tailnet.example --concurrency=16 --minimum=20
}
wait_module_graph() {
  local output=/tmp/mimirelation-module-graph-smoke.log
  for _ in $(seq 1 45); do
    if module_graph >"$output" 2>&1; then cat "$output"; rm -f "$output"; return 0; fi
    sleep 1
  done
  cat "$output" >&2
  rm -f "$output"
  return 1
}
health
systemctl restart mimirelation.service
wait_healthy
wait_module_graph
# Kill the Vite watcher; Process Compose must recreate it without restarting systemd.
pid=$(pgrep -u mimirelation -f "vite.*5173" | head -1)
[[ -n "$pid" ]]
kill "$pid"
wait_healthy
wait_module_graph
systemctl is-active --quiet mimirelation.service
printf "MimiRelation runtime recovery smoke passed\n"
REMOTE
