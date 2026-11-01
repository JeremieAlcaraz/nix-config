#!/bin/sh
set -eu
ROOT=/srv/mimirelation-dev
export PI_CODING_AGENT_DIR="$ROOT/profile"
export PI_OFFLINE=1
export PATH="/root/.local/bin:/opt/infra/mimirelation/node/bin:/usr/local/bin:/usr/bin:/bin"
export SSH_AUTH_SOCK=/run/mimirelation-dev/ssh-agent.sock
cd "$ROOT/mimirelation"
exec /opt/infra/mimirelation-dev/node_modules/.bin/pi \
  --offline --no-extensions --no-mcp --no-prompt-templates --no-themes \
  --provider clover --model gpt-6-luna \
  --session-dir "$ROOT/sessions" \
  --append-system-prompt "$ROOT/context.md" "$@"
