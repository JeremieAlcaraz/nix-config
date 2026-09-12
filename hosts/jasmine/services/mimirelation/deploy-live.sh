#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"; [[ "$MODE" == dry-run || "$MODE" == apply ]] || exit 2
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"; DIR="$ROOT/hosts/jasmine/services/mimirelation"
cat <<EOF
Jasmine MimiRelation runtime plan
  mode: $MODE
  source: /srv/mimirelation/repo (existing Mutagen mirror)
  data: /var/lib/mimirelation/pb_data (unchanged; no migration)
  services: PocketBase 127.0.0.1:8170 + relay 127.0.0.1:8181 + Vite 127.0.0.1:5173
No Tailscale, Notion, backup or data mutation is included.
EOF
[[ "$MODE" == dry-run ]] && exit 0
"$ROOT/ops/mutagen/live-mirror/live-mirror.sh" "$ROOT/hosts/marigold/services/mimirelation-sync/live-mirror.json" check
tailscale ssh root@jasmine 'test -s /etc/mimirelation/mimiremind.env' || {
  echo "missing /etc/mimirelation/mimiremind.env; install the private credential before applying the runtime" >&2
  exit 1
}
files=(runtime-versions.conf install-runtime.sh mimirelation.service)
COPYFILE_DISABLE=1 tar -C "$DIR" -czf - "${files[@]}" | tailscale ssh root@jasmine 'set -euo pipefail; install -d -m 0755 /opt/infra/mimirelation; tar --no-same-owner -xzf - -C /opt/infra/mimirelation; chown root:root /opt/infra/mimirelation/*; chmod -R a+rX /srv/mimirelation/repo; chmod 0755 /opt/infra/mimirelation/install-runtime.sh; /opt/infra/mimirelation/install-runtime.sh; install -m 0644 /opt/infra/mimirelation/mimirelation.service /etc/systemd/system/mimirelation.service; systemctl daemon-reload; systemctl enable mimirelation.service; systemctl restart mimirelation.service'
