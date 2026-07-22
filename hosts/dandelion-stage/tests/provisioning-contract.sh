#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
INVENTORY="$ROOT/hosts/dandelion-stage/inventory.yaml"
CONFIG="$ROOT/hosts/dandelion-stage/configuration.nix"

jq_inventory="$(yq -o=json '.' "$INVENTORY")"
jq -e '
  .kind == "proxmox-lxc"
  and .metadata.name == "dandelion-stage"
  and .spec.placement.hypervisor == "daisy"
  and .spec.placement.ctid == 134
  and .spec.placement.os_template == "local:vztmpl/nixos-dandelion-stage.tar.xz"
  and .spec.resources.cores == 2
  and .spec.resources.memory_mb == 3072
  and .spec.resources.swap_mb == 1024
  and .spec.resources.disk_gb == 64
  and .spec.lxc.unprivileged == true
  and .spec.lxc.onboot == false
  and .spec.lxc.protection == true
  and .spec.os.configuration.flake_attribute == "nixosConfigurations.dandelion-stage"
  and .spec.identity.hostname == "dandelion-stage"
  and .spec.identity.tailscale_name == "dandelion-stage"
  and .spec.workloads[0].runtime == "nixos-service"
  and .spec.secrets.provider == "runtime-env"
' <<<"$jq_inventory" >/dev/null

grep -Fq 'networking.hostName = "dandelion-stage"' "$CONFIG"
grep -Fq 'actions.ENABLED = false' "$CONFIG"
grep -Fq 'mailer.ENABLED = false' "$CONFIG"
grep -Fq 'cron.ENABLED = false' "$CONFIG"
grep -Fq 'mirror.ENABLED = false' "$CONFIG"
if grep -Eq 'tailscale[[:space:]]+serve|tailscale-serve-gitea' "$CONFIG"; then
  echo "staging config must not publish svc:gitea" >&2
  exit 1
fi
if grep -Eq 'docker|podman' "$CONFIG"; then
  echo "staging config must not include a nested container runtime" >&2
  exit 1
fi

provision_plan="$("$ROOT/hosts/dandelion-stage/scripts/provision.sh" dry-run)"
apply_plan="$("$ROOT/hosts/dandelion-stage/scripts/apply.sh" dry-run)"
grep -Fq 'no build, upload, Proxmox, Tailscale, SSH, service, secret or data mutation' <<<"$provision_plan"
grep -Fq 'no build, SSH, service, Tailscale, secret or data mutation' <<<"$apply_plan"

[[ ! -e "$ROOT/hosts/dandelion-stage/secrets/dandelion-stage.yaml" ]]
[[ ! -e "$ROOT/hosts/dandelion-stage/services/gitea/secrets/gitea.yaml" ]]

printf 'Dandelion staging contract: NixOS LXC, temporary identity, native services and dry-run safety passed\n'
