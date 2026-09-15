#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
PROFILE="$ROOT/hosts/marigold/services/mimihome-sync/live-mirror.json"
SOURCE="${MIMIHOME_SOURCE:-$HOME/Downloads/mimihome}"
TARGET="$SOURCE/src/index.css"
REMOTE_HOST="${HEATHER_TAILSCALE_TARGET:-root@heather}"
REMOTE_TARGET=/srv/mimihome/repo/src/index.css
MIRROR="$ROOT/ops/mutagen/live-mirror/live-mirror.sh"
MARKER="mimihome-hmr-smoke-$(date +%s)-$$"

[[ -f "$TARGET" ]] || { echo "missing HMR smoke target: $TARGET" >&2; exit 1; }
command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 127; }

remove_marker() {
  MARKER="$MARKER" TARGET="$TARGET" python3 - <<'PY'
import os
from pathlib import Path
path = Path(os.environ["TARGET"])
marker = f"\n/* {os.environ['MARKER']} */\n"
text = path.read_text()
if text.count(marker) > 1:
    raise SystemExit("HMR marker is unexpectedly duplicated")
path.write_text(text.replace(marker, ""))
PY
  "$MIRROR" "$PROFILE" flush >/dev/null 2>&1 || true
}
trap remove_marker EXIT

before_main="$(tailscale ssh "$REMOTE_HOST" "systemctl show mimihome.service -p MainPID --value")"
before_vite="$(tailscale ssh "$REMOTE_HOST" "pgrep -u mimihome -f 'node.*vite' | head -1")"
[[ "$before_main" =~ ^[1-9][0-9]*$ && "$before_vite" =~ ^[1-9][0-9]*$ ]]
printf '\n/* %s */\n' "$MARKER" >>"$TARGET"
"$MIRROR" "$PROFILE" flush >/dev/null

seen=0
for _ in $(seq 1 40); do
  if tailscale ssh "$REMOTE_HOST" "grep -Fq '$MARKER' '$REMOTE_TARGET' && curl -fsS --max-time 3 -H 'Host: host.tailnet.example' http://127.0.0.1:5173/ >/dev/null"; then
    seen=1
    break
  fi
  sleep 1
done
[[ "$seen" == 1 ]] || { echo "HMR source update did not converge" >&2; exit 1; }
[[ "$(tailscale ssh "$REMOTE_HOST" "systemctl show mimihome.service -p MainPID --value")" == "$before_main" ]]
[[ "$(tailscale ssh "$REMOTE_HOST" "pgrep -u mimihome -f 'node.*vite' | head -1")" == "$before_vite" ]]

remove_marker
trap - EXIT
for _ in $(seq 1 40); do
  if tailscale ssh "$REMOTE_HOST" "! grep -Fq '$MARKER' '$REMOTE_TARGET'"; then
    [[ "$(tailscale ssh "$REMOTE_HOST" "systemctl show mimihome.service -p MainPID --value")" == "$before_main" ]]
    [[ "$(tailscale ssh "$REMOTE_HOST" "pgrep -u mimihome -f 'node.*vite' | head -1")" == "$before_vite" ]]
    printf 'Mimihome HMR smoke passed: CSS update and cleanup converged without restarting Vite or its supervisor.\n'
    exit 0
  fi
  sleep 1
done
echo "HMR smoke cleanup did not converge" >&2
exit 1
