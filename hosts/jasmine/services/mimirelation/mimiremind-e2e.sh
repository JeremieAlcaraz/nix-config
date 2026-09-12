#!/usr/bin/env bash
set -euo pipefail

HOST=jasmine
tailscale ssh root@"$HOST" 'bash -s' <<'REMOTE'
set -euo pipefail
credential=/etc/mimirelation/mimiremind.env
script=/srv/mimirelation/repo/scripts/mimiremind-live-smoke.mjs
[[ "$(stat -c '%U:%G:%a' "$credential")" == root:root:600 ]]
[[ -f "$script" ]]
set -a
# shellcheck disable=SC1090
source "$credential"
set +a
[[ "$MIMIREMIND_URL" == https://host.tailnet.example ]]
export HOME=/srv/mimirelation
export PATH=/opt/infra/mimirelation/node/bin:/usr/local/bin:/usr/bin:/bin
/usr/sbin/runuser -u mimirelation --preserve-environment -- node "$script"
unset MIMIREMIND_API_TOKEN
REMOTE
