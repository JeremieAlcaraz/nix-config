#!/bin/sh
set -eu
ROOT=/srv/mimirelation-dev
# Checkouts live directly under /srv (convention /srv/<projet> and /srv/<projet>.<variante>).
SRV=/srv
export PI_CODING_AGENT_DIR="$ROOT/profile"
export PI_OFFLINE=1
export PATH="/root/.local/bin:/opt/infra/mimirelation/node/bin:/usr/local/bin:/usr/bin:/bin"
# Optional Mac relay remains available; Git core.sshCommand uses the host key.
export SSH_AUTH_SOCK=/run/mimirelation-dev/ssh-agent.sock
# Only the path is exported, never the API token. Existing sessions need no restart.
export GITEA_CONFIG_PATH=/var/lib/mimirelation-gitea/tea.json
CHECKOUT="$SRV/mimirelation"
SESSIONS="$ROOT/sessions"
CONTEXT="$ROOT/context.md"
if [ "${1:-}" = --variant ]; then
  [ "${2:-}" = pi-engine ] || { echo 'Unknown variant; expected: pi-engine' >&2; exit 2; }
  CHECKOUT="$SRV/mimirelation.pi-engine"
  SESSIONS="$ROOT/sessions/pi-engine"
  CONTEXT="$ROOT/experiment/context.md"
  shift 2
fi
umask 077
mkdir -p "$SESSIONS"
cd "$CHECKOUT"
exec /opt/infra/mimirelation-dev/node_modules/.bin/pi \
  --offline --no-extensions --no-mcp --no-prompt-templates --no-themes \
  --provider clover --model gpt-6-luna \
  --session-dir "$SESSIONS" \
  --append-system-prompt "$CONTEXT" "$@"
