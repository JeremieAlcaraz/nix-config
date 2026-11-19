#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

python3 "$ROOT/scripts/inventory/validate-host-inventory.py" --strict >"$tmp/strict.out"
inventory_count="$(find "$ROOT/hosts" -mindepth 2 -maxdepth 2 -name inventory.yaml | wc -l | tr -d ' ')"
grep -q "SUMMARY v1=$inventory_count legacy=0 ok=$inventory_count warn=0 fail=0" "$tmp/strict.out"

expected_hosts=(
  acacia aster bellflower calendula camellia carnation clover crocus dandelion
  foxglove fuchsia hawthorn hyacinth iris larkspur magnolia marigold mimosa
  muscari myosotis orchid poppy seedling snowdrop whitelily
)
for host in "${expected_hosts[@]}"; do
  inventory="$ROOT/hosts/$host/inventory.yaml"
  test -f "$inventory"
  test -f "$ROOT/hosts/$host/README.md"
  test "$(yq -r '.api_version' "$inventory")" = 'infra.jeremiealcaraz.com/v1'
  test "$(yq -r '.metadata.name' "$inventory")" = "$host"
  test "$(yq -r '.spec.management.check.command' "$inventory")" != null
  lifecycle="$(yq -r '.metadata.lifecycle' "$inventory")"
  if [[ "$lifecycle" == active || "$lifecycle" == template ]]; then
    test -f "$ROOT/hosts/$host/runbook.md"
  fi
done

assert_value() {
  local host="$1" query="$2" expected="$3"
  actual="$(yq -r "$query" "$ROOT/hosts/$host/inventory.yaml")"
  test "$actual" = "$expected" || {
    printf '%s %s: actual=%s expected=%s\n' "$host" "$query" "$actual" "$expected" >&2
    exit 1
  }
}

assert_value crocus '.kind' proxmox-node
assert_value iris '.kind' proxmox-node
assert_value muscari '.kind' proxmox-node
assert_value magnolia '.spec.placement.vmid' 100
assert_value whitelily '.metadata.lifecycle' retired
assert_value whitelily '.spec.placement.vmid' 102
assert_value mimosa '.spec.placement.hypervisor' iris
assert_value dandelion '.kind' proxmox-lxc
assert_value dandelion '.spec.placement.hypervisor' daisy
assert_value dandelion '.spec.placement.ctid' 134
assert_value hawthorn '.spec.placement.template.host' verbena
assert_value myosotis '.spec.placement.clone' full
assert_value snowdrop '.spec.placement.vmid' 111
assert_value snowdrop '.metadata.legacy_names[0]' ubuntu-vm-config
assert_value acacia '.spec.os.distribution' ubuntu
assert_value marigold '.kind' physical
assert_value orchid '.kind' external-device
assert_value poppy '.metadata.lifecycle' retired
assert_value foxglove '.metadata.lifecycle' retired
assert_value seedling '.kind' template
assert_value seedling '.spec.os.release' 13

for host in aster calendula hyacinth camellia clover bellflower fuchsia larkspur carnation; do
  assert_value "$host" '.kind' proxmox-lxc
  assert_value "$host" '.spec.placement.hypervisor' crocus
  if [[ "$host" == hyacinth ]]; then
    # infra#901: CT136 is a fresh Debian CT, not a seedling linked clone.
    assert_value "$host" '.spec.placement.clone' none
  else
    assert_value "$host" '.spec.placement.template.host' seedling
  fi
  assert_value "$host" '.spec.lxc.unprivileged' true
  assert_value "$host" '.spec.lxc.features.nesting' true
  assert_value "$host" '.spec.lxc.devices.tun' true
  assert_value "$host" '.spec.lxc.network.bridge' vmbr0
  assert_value "$host" '.spec.lxc.network.ipv4' dhcp
  assert_value "$host" '.spec.lxc.expected_state' running
done

for host in aster calendula hyacinth clover bellflower fuchsia larkspur carnation seedling; do
  manifest="$ROOT/hosts/$host/secrets/$host.yaml.example"
  documentation="$ROOT/hosts/$host/secrets/README.md"
  test -f "$manifest"
  test -f "$documentation"
  yq -e '.runtime_env | type == "!!map" and length > 0' "$manifest" >/dev/null
done

if rg -n '^(host|role|lifecycle|status|platform|runtime|checks):' \
  "$ROOT"/hosts/{aster,bellflower,calendula,camellia,carnation,clover,foxglove,fuchsia,hyacinth,larkspur,poppy,seedling}/inventory.yaml; then
  echo 'legacy top-level inventory keys remain' >&2
  exit 1
fi

for inventory in "$ROOT"/hosts/*/inventory.yaml; do
  while IFS=$'\t' read -r name source; do
    [[ -z "$name" ]] && continue
    test "$source" = "services/$name"
    test -d "$(dirname "$inventory")/$source"
  done < <(yq -r '.spec.workloads[]? | [.name, .source] | @tsv' "$inventory")
done

"$ROOT/scripts/inventory/check-host-skeleton.py" --root "$ROOT" >/dev/null

python3 "$ROOT/scripts/inventory/check-obsolete-paths.py" --root "$ROOT" >/dev/null

echo 'remaining fleet normalization tests passed'
