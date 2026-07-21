#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;; esac
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
"$ROOT/hosts/daisy/scripts/app-check.sh" twenty >/dev/null

cat <<'EOF'
Gardenia/Twenty is intentionally paused.
The declaration, release pins, compose stack, backup preparation and rollback
instructions are versioned, but normal host management must not start CT126.
EOF

if [[ "$MODE" == apply ]]; then
  echo "Refusing apply: resume/rebuild of Twenty requires a dedicated approved runtime operation." >&2
  exit 1
fi

echo "DRY RUN: no Proxmox, SSH, Tailscale, Podman, service, secret or data mutation was performed."
