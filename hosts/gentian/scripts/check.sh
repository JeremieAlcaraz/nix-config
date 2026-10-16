#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
"$ROOT/ops/proxmox/lxc-app-host/provision-host.sh" --host gentian check
# Les substitutions sont évaluées sur le CT, jamais sur le contrôleur.
# shellcheck disable=SC2016
tailscale ssh root@gentian 'set -eu; test "$(hostname -s)" = gentian; test "$(id -u)" = 0; systemctl is-active ssh tailscaled; test "$(systemctl --failed --no-legend --plain | wc -l)" -eq 0'
echo 'gentian : identité, configuration, SSH et services vérifiés en lecture seule'
