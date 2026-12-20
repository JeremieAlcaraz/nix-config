#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TASK="$ROOT/hosts/aster/scripts/pi-task-run.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export ASTER_RUNS_DIR="$tmp/runs" CALLS="$tmp/calls"
export PATH="$tmp/bin:$PATH"
mkdir -p "$tmp/bin" "$ASTER_RUNS_DIR/example/logs"
printf 'STARTED_AT=fixture\n' > "$ASTER_RUNS_DIR/example/metadata.env"
printf 'fixture output\n' > "$ASTER_RUNS_DIR/example/logs/worker.log"
cat > "$tmp/bin/ssh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s %s\n' "${0##*/}" "$1" >> "$CALLS"
[[ "${FAKE_SSH_FAIL:-0}" == 0 ]] || exit 255
shift
if [[ "$1" == 'pct exec 112 -- '* ]]; then
  bash -c "${1#pct exec 112 -- }"
else
  bash -c "$1"
fi
EOF
chmod +x "$tmp/bin/ssh"
cat > "$tmp/bin/tailscale" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1" == ssh && "$2" == root@aster ]]
printf 'tailscale %s\n' "$2" >> "$CALLS"
[[ "${FAKE_SSH_FAIL:-0}" == 0 ]] || exit 255
[[ "$3" == 'sh -lc '* ]]
bash -c "$3"
EOF
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/tmux"
chmod +x "$tmp/bin/tailscale" "$tmp/bin/tmux"
for transport in pct direct; do
  export ASTER_TASK_TRANSPORT="$transport"
  : > "$CALLS"
  bash "$TASK" list | grep 'example.*stopped.*fixture'
  bash "$TASK" status example | grep 'tmux: stopped'
  bash "$TASK" collect example --dest "$tmp/$transport"
  cmp "$tmp/$transport/logs/worker.log" "$ASTER_RUNS_DIR/example/logs/worker.log"
  if [[ "$transport" == direct ]]; then target='tailscale root@aster'; else target='ssh crocus'; fi
  [[ "$(sort -u "$CALLS")" == "$target" ]]
done
: > "$CALLS"
rc=0
FAKE_SSH_FAIL=1 ASTER_TASK_TRANSPORT=direct bash "$TASK" list || rc=$?
[[ "$rc" == 255 && "$(< "$CALLS")" == 'tailscale root@aster' ]]
: > "$CALLS"
if ASTER_TASK_TRANSPORT=typo bash "$TASK" list; then exit 1; fi
[[ ! -s "$CALLS" ]]
printf 'Aster transport fixtures OK\n'
