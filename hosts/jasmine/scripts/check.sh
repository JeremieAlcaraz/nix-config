#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/jasmine/services/mimirelation"

"$ROOT/ops/proxmox/lxc-app-host/provision-host.sh" --host jasmine check

archive="$(mktemp)"
trap 'rm -f "$archive"' EXIT
tar --no-xattrs -C "$SERVICE_DIR" -cf "$archive" check-host.sh check-runtime.sh
# The quoted variables intentionally expand in the remote shell, not locally.
# shellcheck disable=SC2016
tailscale ssh root@jasmine \
  'set -euo pipefail; stage=$(mktemp -d); trap '\''rm -rf "$stage"'\'' EXIT; tar -C "$stage" -xf -; chmod 0755 "$stage/check-host.sh" "$stage/check-runtime.sh"; "$stage/check-host.sh"; if systemctl list-unit-files --no-legend mimirelation.service 2>/dev/null | grep -q '^mimirelation.service'; then "$stage/check-runtime.sh"; fi' \
  < "$archive"
