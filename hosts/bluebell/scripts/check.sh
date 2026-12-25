#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/bluebell/services/content"

"$ROOT/ops/proxmox/lxc-app-host/provision-host.sh" --host bluebell check
"$ROOT/hosts/bluebell/scripts/dns.sh" check

archive="$(mktemp)"
trap 'rm -f "$archive"' EXIT
tar -C "$SERVICE_DIR" -cf "$archive" check-prerequisites.sh git-workspace.sh .CONTENT_GIT_WORKSPACE check.sh
# The quoted variables intentionally expand in the remote shell, not locally.
# shellcheck disable=SC2016
tailscale ssh root@bluebell \
  'set -euo pipefail; stage=$(mktemp -d); trap '\''rm -rf "$stage"'\'' EXIT; tar -C "$stage" -xf -; chmod 0755 "$stage"/*.sh; "$stage/check.sh"' \
  < "$archive"

tailscale ping -c 1 host.tailnet.example >/dev/null
curl --fail --silent --show-error --output /dev/null https://host.tailnet.example/
curl --fail --silent --show-error --output /dev/null https://host.tailnet.example/health
