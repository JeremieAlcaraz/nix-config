#!/usr/bin/env bash
# Contrôle read-only de la frontière Proxmox/Tailscale. Le workspace se vérifie
# séparément avec `just workspace plan|access-check begonia mimicompo`.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec "$HERE/provision.sh" check
