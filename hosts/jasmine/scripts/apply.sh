#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
case "$MODE" in
  dry-run|apply) ;;
  *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/jasmine/services/mimirelation"

for file in prepare-host.sh check-host.sh deploy-live.sh install-runtime.sh mimirelation.service runtime-versions.conf README.md backup/README.md; do
  [[ -f "$SERVICE_DIR/$file" ]] || { echo "missing MimiRelation host declaration: $file" >&2; exit 1; }
done

cat <<EOF
Jasmine MimiRelation host-boundary plan
  mode:          $MODE
  target:        root@jasmine (Tailscale SSH)
  runtime user:  mimirelation
  mirror root:   /srv/mimirelation/repo (reconstructible; infra #735)
  data root:     /var/lib/mimirelation/pb_data (persistent; infra #733)
  runtime state: /var/lib/mimirelation/runtime
  cache root:    /var/cache/mimirelation
EOF

if [[ "$MODE" == dry-run ]]; then
  cat <<'EOF'
DRY RUN: no SSH connection, user, directory, mirror, package, service, data, Tailscale, or Notion mutation was performed.
Apply creates only the non-login runtime user and empty ownership boundaries. Runtime convergence is performed separately by `just mimirelation-runtime-apply jasmine`.
EOF
  exit 0
fi

command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 1; }
archive="$(mktemp)"
trap 'rm -f "$archive"' EXIT
tar --no-xattrs -C "$SERVICE_DIR" -cf "$archive" prepare-host.sh check-host.sh
# The quoted variables intentionally expand in the remote shell, not locally.
# shellcheck disable=SC2016
tailscale ssh root@jasmine \
  'set -euo pipefail; stage=$(mktemp -d); trap '\''rm -rf "$stage"'\'' EXIT; tar -C "$stage" -xf -; chmod 0755 "$stage/prepare-host.sh" "$stage/check-host.sh"; "$stage/prepare-host.sh"; "$stage/check-host.sh"' \
  < "$archive"
