#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

log() { printf '[bellflower-check] %s\n' "$*"; }

log "checking declared Proxmox runtime"
"$ROOT/scripts/inventory/check-host-runtime.sh" --host bellflower

log "checking Matrix containers"
tailscale ssh root@bellflower 'set -euo pipefail
[[ "$(nerdctl inspect -f "{{.State.Status}}" matrix-tuwunel)" == running ]]
[[ "$(nerdctl inspect -f "{{.State.Status}}" matrix-gmessages)" == running ]]'

log "checking listeners"
tailscale ssh root@bellflower 'set -euo pipefail
ss -ltn | grep -qE "127[.]0[.]0[.]1:8008[[:space:]]"
ss -ltn | grep -qE "[:.]29336[[:space:]]"
ss -ltn | grep -qE "[:.]8443[[:space:]]"'

log "checking backup timer and latest result"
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
assert manifest["consistency"] == "containers-paused; sqlite-online-backup"
assert manifest["paused_seconds"] <= 30
assert (root / "tuwunel-data" / "CURRENT").is_file()
assert list((root / "tuwunel-data").glob("*.sst"))
assert (root / "bridge" / "data" / "config.yaml").is_file()
assert (root / "bridge" / "data" / "registration.yaml").is_file()
database = root / "bridge" / "data" / "gmessages.db"
connection = sqlite3.connect(f"file:{database}?mode=ro&immutable=1", uri=True)
assert connection.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
connection.close()
PY'

log "OK"
