#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

log() { printf '[bellflower-check] %s\n' "$*"; }

log "checking declared Proxmox runtime"
"$ROOT/scripts/inventory/check-host-runtime.sh" --host bellflower

log "checking Matrix containers"
# shellcheck disable=SC2016 # Evaluated remotely on Bellflower.
tailscale ssh root@bellflower 'set -euo pipefail
[[ "$(nerdctl inspect -f "{{.State.Status}}" matrix-gmessages)" == running ]]'

log "checking listeners"
tailscale ssh root@bellflower 'set -euo pipefail
ss -ltn | grep -qE "[:.]29336[[:space:]]"
curl -fsS http://host.tailnet.example:8008/_matrix/client/versions >/dev/null'

log "checking backup timer and latest result"
# shellcheck disable=SC2016 # Evaluated remotely on Bellflower.
tailscale ssh root@bellflower 'set -euo pipefail
systemctl is-enabled --quiet matrix-gmessages-restic-backup.timer
systemctl is-active --quiet matrix-gmessages-restic-backup.timer
test "$(systemctl show matrix-gmessages-restic-backup.service -p Result --value)" = success'

log "checking staged backup structure"
tailscale ssh root@bellflower 'python3 - <<"PY"
from pathlib import Path
import json
import sqlite3
root = Path("/var/lib/bellflower-backup/matrix-gmessages")
manifest = json.load((root / "manifest.json").open())
assert manifest["consistency"] == "bridge-paused; sqlite-online-backup"
assert manifest["paused_seconds"] <= 30
assert (root / "bridge" / "data" / "config.yaml").is_file()
assert (root / "bridge" / "data" / "registration.yaml").is_file()
database = root / "bridge" / "data" / "gmessages.db"
connection = sqlite3.connect(f"file:{database}?mode=ro&immutable=1", uri=True)
assert connection.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
connection.close()
PY'

log "OK"
