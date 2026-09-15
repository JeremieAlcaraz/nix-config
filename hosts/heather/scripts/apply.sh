#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
case "$MODE" in
  dry-run|apply) ;;
  *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

cat <<EOF
Heather base convergence plan
  mode:          $MODE
  target:        root@heather (Tailscale SSH)
  machine:       Daisy / CT 158 / Debian 12
  workload:      Mimihome runtime deferred to infra #781
  mirror:        Mutagen session deferred to infra #780
  persistent:    PocketBase migration and backup deferred to infra #782
  publication:   svc:mimihome and Notion deferred to infra #783
EOF

if [[ "$MODE" == dry-run ]]; then
  cat <<'EOF'
DRY RUN: no SSH, package, service, secret, data, Tailscale or Notion mutation was performed.
The machine boundary is fully owned by host-provision; this issue intentionally installs no application runtime.
EOF
  exit 0
fi

# No post-provision package or service mutation belongs to #779. An explicit apply
# only certifies that the separately provisioned machine boundary matches Git.
"$ROOT/ops/proxmox/lxc-app-host/provision-host.sh" --host heather check
cat <<'EOF'
Heather base boundary is converged. No application, mirror, data or publication change was performed.
EOF
