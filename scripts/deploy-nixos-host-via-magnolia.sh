#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo 'Usage: deploy-nixos-host-via-magnolia.sh <host> <DEPLOY-NIXOS-host>' >&2
}

TARGET="${1:-}"
CONFIRMATION="${2:-}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[[ "$TARGET" =~ ^[a-z][a-z0-9-]*$ ]] || { usage; exit 2; }
[[ "$CONFIRMATION" == "DEPLOY-NIXOS-$TARGET" ]] || {
  echo "deployment requires exact confirmation: DEPLOY-NIXOS-$TARGET" >&2
  exit 2
}
INVENTORY="$ROOT/hosts/$TARGET/inventory.yaml"
[[ -f "$INVENTORY" ]] || { echo "unknown inventory host: $TARGET" >&2; exit 1; }
flake_attribute="$(yq -r '.spec.os.configuration.flake_attribute // ""' "$INVENTORY")"
host_kind="$(yq -r '.kind // ""' "$INVENTORY")"
[[ "$flake_attribute" == "nixosConfigurations.$TARGET" ]] || {
  echo "$TARGET is not a matching NixOS flake target" >&2
  exit 1
}

echo "Deploying $TARGET through Magnolia's cache-first workflow"
ssh -o BatchMode=yes -o ConnectTimeout=10 magnolia bash -s -- "$TARGET" "$host_kind" <<'MAGNOLIA'
set -euo pipefail
target="$1"
host_kind="$2"
cd /etc/nixos
sudo git fetch origin
sudo git reset --hard origin/main
system_path="$(nix build --no-link --print-out-paths ".#nixosConfigurations.${target}.config.system.build.toplevel")"
ssh -o BatchMode=yes -o ConnectTimeout=10 "$target" bash -s -- "$target" "$system_path" "$host_kind" <<'TARGET_HOST'
set -euo pipefail
target="$1"
system_path="$2"
host_kind="$3"
cd /etc/nixos
sudo git fetch origin
sudo git reset --hard origin/main
[[ "$(hostname)" == "$target" ]]
# NixOS LXC targets cannot perform sandboxed local builds. Pull their exact
# prebuilt closure first; VM targets keep the ordinary cache/substitution flow.
if [[ "$host_kind" == proxmox-lxc ]]; then
  sudo nix copy --from http://magnolia:5000 "$system_path"
fi
sudo nixos-rebuild switch --flake ".#$target"
TARGET_HOST
MAGNOLIA

echo "NixOS deployment completed: $TARGET"
