#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
INVENTORY="$ROOT/hosts/jonquil/inventory.yaml"
fail() { echo "jonquil host test failed: $*" >&2; exit 1; }

[[ -f "$INVENTORY" ]] || fail "inventory missing"
[[ "$(yq -r '.api_version' "$INVENTORY")" == "infra.jeremiealcaraz.com/v1" ]] || fail "wrong inventory API"
[[ "$(yq -r '.metadata.name' "$INVENTORY")" == jonquil ]] || fail "wrong host identity"
[[ "$(yq -r '.metadata.environment' "$INVENTORY")" == personal ]] || fail "wrong environment"
[[ "$(yq -r '.spec.placement.hypervisor' "$INVENTORY")" == daisy ]] || fail "wrong hypervisor"
[[ "$(yq -r '.spec.placement.ctid' "$INVENTORY")" == 159 ]] || fail "wrong CTID"
[[ "$(yq -r '.spec.placement.storage' "$INVENTORY")" == local-zfs ]] || fail "wrong storage"
[[ "$(yq -r '.spec.resources.cores' "$INVENTORY")" == 2 ]] || fail "wrong core count"
[[ "$(yq -r '.spec.resources.memory_mb' "$INVENTORY")" == 2048 ]] || fail "wrong memory"
[[ "$(yq -r '.spec.resources.swap_mb' "$INVENTORY")" == 512 ]] || fail "wrong swap"
[[ "$(yq -r '.spec.resources.disk_gb' "$INVENTORY")" == 24 ]] || fail "wrong disk"
[[ "$(yq -r '.spec.lxc.unprivileged' "$INVENTORY")" == true ]] || fail "must be unprivileged"
[[ "$(yq -r '.spec.lxc.features.nesting' "$INVENTORY")" == true ]] || fail "nesting missing"
[[ "$(yq -r '.spec.lxc.devices.tun' "$INVENTORY")" == true ]] || fail "TUN missing"
[[ "$(yq -r '.spec.lxc.onboot' "$INVENTORY")" == true ]] || fail "onboot must be enabled"
[[ "$(yq -r '.spec.lxc.protection' "$INVENTORY")" == false ]] || fail "protection must remain false"
[[ "$(yq -r '.spec.backup.required' "$INVENTORY")" == true ]] || fail "backup must be required"
[[ "$(yq -r '.spec.backup.configured' "$INVENTORY")" == true ]] || fail "backup must be configured after certified backup and restore proof"
[[ "$(yq -r '.spec.management.reconstruction.restore_required' "$INVENTORY")" == true ]] || fail "restore must be required"

mapfile_supported=true
if ! type mapfile >/dev/null 2>&1; then mapfile_supported=false; fi
if [[ "$mapfile_supported" == true ]]; then
  mapfile -t paths < <(yq -r '.spec.workloads[0].data_paths[]' "$INVENTORY")
  [[ " ${paths[*]} " == *" /srv/mimijob/repo "* ]] || fail "mirror path missing"
  [[ " ${paths[*]} " == *" /var/lib/mimijob "* ]] || fail "state path missing"
  [[ " ${paths[*]} " == *" /var/cache/mimijob "* ]] || fail "cache path missing"
else
  for expected in /srv/mimijob/repo /var/lib/mimijob /var/cache/mimijob; do
    yq -e ".spec.workloads[0].data_paths[] | select(. == \"$expected\")" "$INVENTORY" >/dev/null || fail "$expected missing"
  done
fi

for script in provision apply check; do
  [[ -x "$ROOT/hosts/jonquil/scripts/$script.sh" ]] || fail "$script.sh is not executable"
  ! grep -q 'INFRA_PLACEHOLDER' "$ROOT/hosts/jonquil/scripts/$script.sh" || fail "$script.sh is still a placeholder"
done
grep -Fq 'services/mimijob/backup/check.sh' "$ROOT/hosts/jonquil/scripts/check.sh" || fail "certified backup missing from host check"

provision_plan="$("$ROOT/hosts/jonquil/scripts/provision.sh" dry-run)"
[[ "$provision_plan" == *"daisy / CT 159"* ]] || fail "provision dry-run does not target CT 159"
[[ "$provision_plan" == *"no Proxmox, SSH, Tailscale, service, secret or data mutation"* ]] || fail "provision dry-run boundary missing"
apply_plan="$("$ROOT/hosts/jonquil/scripts/apply.sh" dry-run)"
[[ "$apply_plan" == *"supervised Mimijob runtime declared by infra #788"* ]] || fail "runtime declaration missing"
[[ "$apply_plan" == *"no SSH, package download, dependency install, systemd or runtime mutation"* ]] || fail "apply dry-run boundary missing"

find "$ROOT/hosts/jonquil" -type f \( \( -name '*.env' ! -path '*/services/mimijob/backup/mimijob-restic-backup.env' \) -o -name 'auth.json' -o -name 'model-api-key' \) -print -quit | grep -q . \
  && fail "runtime credential found in repository declaration"

printf '%s\n' 'jonquil host declaration and dry-run boundaries passed'
