#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
case "$MODE" in
  dry-run|apply) ;;
  *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

cat <<EOF
Jonquil base convergence plan
  mode:          $MODE
  target:        root@jonquil (Tailscale SSH)
  machine:       Daisy / CT 159 / Debian 12
  workload:      Mimijob runtime deferred to infra #788
  mirror:        Mutagen session deferred to infra #787
  persistent:    PocketBase import and backup deferred to infra #789 and #790
  publication:   svc:mimijob deferred to infra #791
  inventory:     Notion Machines deferred to infra #792
EOF

if [[ "$MODE" == dry-run ]]; then
  cat <<'EOF'
DRY RUN: no SSH, package, service, secret, data, Tailscale or Notion mutation was performed.
The machine boundary is fully owned by host-provision; this issue intentionally installs no application runtime.
EOF
  exit 0
fi

# No post-provision package or service mutation belongs to #786. An explicit
# apply only certifies that the separately provisioned machine matches Git.
"$ROOT/ops/proxmox/lxc-app-host/provision-host.sh" --host jonquil check
cat <<'EOF'
Jonquil base boundary is converged. No application, mirror, data or publication change was performed.
EOF
