#!/usr/bin/env bash
set -euo pipefail

# Run on Magnolia: Nix evaluation is not permitted on Marigold.
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
cd "$root"
for host in dandelion dandelion-stage; do
  settings="$(nix eval --json ".#nixosConfigurations.$host.config.services.gitea.settings.server")"
  if [[ "$host" == dandelion ]]; then
    jq -e '.SSH_DOMAIN == "host.tailnet.example" and .SSH_PORT == 22 and .SSH_LISTEN_PORT == 2222 and .START_SSH_SERVER == true' <<<"$settings" >/dev/null
  else
    jq -e '.SSH_DOMAIN == "host.tailnet.example" and .SSH_PORT == 2222 and .SSH_LISTEN_PORT == 2222 and .START_SSH_SERVER == true' <<<"$settings" >/dev/null
  fi
done
printf 'Gitea production and staging SSH settings verified\n'
