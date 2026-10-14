#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
MODE="${1:-dry-run}"
CONFIRM="${2:-}"
PLAN="$ROOT/hosts/clover/services/cliproxyapi/release.json"
WORKER="$ROOT/hosts/clover/scripts/upgrade-cliproxyapi.py"
case "$MODE" in dry-run|preflight|apply|status|finish) ;; *) echo 'invalid mode' >&2; exit 2;; esac
if [[ "$MODE" == apply || "$MODE" == finish ]]; then
  [[ "$CONFIRM" == clover-v8.0.29 ]] || { echo 'explicit confirmation clover-v8.0.29 required' >&2; exit 2; }
fi
if [[ "$MODE" == dry-run ]]; then
  python3 - "$PLAN" "$WORKER" <<'PY'
import hashlib, json, pathlib, sys
plan = json.loads(pathlib.Path(sys.argv[1]).read_text())
print(json.dumps({'target': 'crocus/CT115/clover', 'release': plan, 'worker_sha256': hashlib.sha256(pathlib.Path(sys.argv[2]).read_bytes()).hexdigest(), 'sequence': ['verify artifact and old binary', 'pause backup timer and stop writer', 'encrypted Restic snapshot without prune', 'isolated exact-snapshot restore and checksums', 'probe isolated auth/config on loopback', 'atomic binary swap, unchanged config bytes, mode 0600', 'owner HTTPS/API postflight', 'finish resumes timer and cleans isolated secrets'], 'automatic_replay': False, 'automatic_data_restore': False, 'remote_changes': False}, indent=2))
PY
  exit 0
fi
if [[ "$MODE" == apply ]]; then
  head="$(GIT_TERMINAL_PROMPT=0 git ls-remote --heads https://host.tailnet.example/jeremiealcaraz/cliproxyapi.git refs/heads/main)"
  [[ "$head" == $'5fc580b1d72d87a7bcfe5cfb6f479c1aea5625b3\trefs/heads/main' ]] || { echo 'fork source changed; refusing' >&2; exit 1; }
fi
ENCODED="$(python3 - "$PLAN" <<'PY'
import base64, json, pathlib, sys
print(base64.b64encode(json.dumps(json.loads(pathlib.Path(sys.argv[1]).read_text()), sort_keys=True).encode()).decode())
PY
)"
# This reviewed project-owned worker has a fixed host, release, service and data scope.
# It is not an arbitrary remote shell facility. Never replay an uncertain apply.
ssh -o BatchMode=yes -o ConnectTimeout=10 crocus \
  "pct exec 115 -- python3 - '$MODE' '$CONFIRM' '$ENCODED'" < "$WORKER"
