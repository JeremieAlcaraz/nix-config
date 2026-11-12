#!/bin/sh
set -eu
PILOT_ROOT=/srv/pi-worker/runs/mimirelation-tuios-pilot
export PI_CODING_AGENT_DIR="$PILOT_ROOT/profile"
export PATH="/root/.local/bin:/opt/node-v22.19.0-linux-x64/bin:/usr/local/bin:/usr/bin:/bin"
cd "$PILOT_ROOT/repo"
exec /usr/local/bin/pi --offline --no-extensions --no-skills --no-prompt-templates --no-themes \
  --provider clover --model gpt-6-luna \
  --session-dir "$PILOT_ROOT/sessions" \
  --append-system-prompt "$PILOT_ROOT/context.md" "$@"
