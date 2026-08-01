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
[[ "$flake_attribute" == "nixosConfigurations.$TARGET" ]] || {
  echo "$TARGET is not a matching NixOS flake target" >&2
  exit 1
}

echo "Deploying $TARGET through Magnolia's cache-first workflow"
ssh -o BatchMode=yes -o ConnectTimeout=10 magnolia bash -s -- "$TARGET" <<'MAGNOLIA'
set -euo pipefail
target="$1"
cd /etc/nixos
sudo git fetch origin
sudo git reset --hard origin/main
nix build ".#nixosConfigurations.${target}.config.system.build.toplevel"
ssh -o BatchMode=yes -o ConnectTimeout=10 "$target" bash -s -- "$target" <<'TARGET_HOST'
set -euo pipefail
target="$1"
cd /etc/nixos
sudo git fetch origin
sudo git reset --hard origin/main
[[ "$(hostname)" == "$target" ]]
sudo nixos-rebuild switch --flake ".#$target"
TARGET_HOST
MAGNOLIA

echo "NixOS deployment completed: $TARGET"
