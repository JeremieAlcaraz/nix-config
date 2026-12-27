#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
case "$MODE" in
  dry-run|prerequisites|apply) ;;
  *) echo "Usage: apply.sh [dry-run|prerequisites|apply]" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/bluebell/services/content"

for file in \
  bootstrap.sh runtime-versions.env check-prerequisites.sh \
  apply-runtime.sh content.conf content.service content-live-dev.conf content-live-dev.service git-workspace.sh .CONTENT_GIT_WORKSPACE check.sh smoke.sh workspace/prepare-runtime.sh; do
  [[ -f "$SERVICE_DIR/$file" ]] || { echo "missing content declaration: $file" >&2; exit 1; }
done

cat <<EOF
Bluebell persistent content runtime plan
  mode:          $MODE
  target:        root@bluebell (Tailscale SSH)
  source:        $SERVICE_DIR
  runtime user:  contentdev
  code:          /srv/mimicontent (Git checkout, read-only for the service)
  content root:  /srv/mimicontent/content (same checkout, read-only until #763)
  state root:    /var/lib/content/runtime
  cache root:    /var/cache/content
  app:           127.0.0.1:5174 (loopback only, API and interface)
  browser UI:    https://host.tailnet.example (svc:content)
  supervisor:    systemd -> compiled release (/opt/mimicontent/releases/current)
  development:   content-live-dev.service, on demand: Process Compose -> Air + Vite
EOF

if [[ "$MODE" == dry-run ]]; then
  cat <<'EOF'
DRY RUN: no SSH connection, package installation, dependency convergence, service enablement or restart was performed.
Use `prerequisites` only during first reconstruction before the workspace exists. Normal `apply` requires the separately provisioned MimiContent Git workspace, converges remote dependencies, validates systemd and Process Compose, and enables the read-only runtime. It never provisions a workspace implicitly.
EOF
  exit 0
fi

command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 1; }

if [[ "$MODE" == prerequisites ]]; then
  archive="$(mktemp)"
  trap 'rm -f "$archive"' EXIT
  tar -C "$SERVICE_DIR" -cf "$archive" bootstrap.sh runtime-versions.env check-prerequisites.sh
  # The quoted variables intentionally expand in the remote shell, not locally.
  # shellcheck disable=SC2016
  tailscale ssh root@bluebell \
    'set -euo pipefail; stage=$(mktemp -d); trap '\''rm -rf "$stage"'\'' EXIT; tar -C "$stage" -xf -; chmod 0755 "$stage/bootstrap.sh" "$stage/check-prerequisites.sh"; "$stage/bootstrap.sh"; "$stage/check-prerequisites.sh"' \
    < "$archive"
  exit 0
fi

"$ROOT/hosts/bluebell/scripts/dns.sh" apply

archive="$(mktemp)"
trap 'rm -f "$archive"' EXIT
tar -C "$SERVICE_DIR" -cf "$archive" \
  bootstrap.sh runtime-versions.env check-prerequisites.sh \
  apply-runtime.sh content.conf content.service content-live-dev.conf content-live-dev.service git-workspace.sh .CONTENT_GIT_WORKSPACE check.sh smoke.sh workspace/prepare-runtime.sh
# The quoted variables intentionally expand in the remote shell, not locally.
# shellcheck disable=SC2016
tailscale ssh root@bluebell \
  'set -euo pipefail; stage=$(mktemp -d); trap '\''rm -rf "$stage"'\'' EXIT; tar -C "$stage" -xf -; chmod 0755 "$stage/bootstrap.sh" "$stage/check-prerequisites.sh" "$stage/apply-runtime.sh" "$stage/git-workspace.sh" "$stage/check.sh" "$stage/smoke.sh"; "$stage/bootstrap.sh"; "$stage/apply-runtime.sh"; "$stage/check.sh" local' \
  < "$archive"
