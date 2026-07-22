#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

python3 "$ROOT/scripts/inventory/validate-host-inventory.py" --strict >"$tmp/strict.out"
grep -q 'SUMMARY v1=41 legacy=0 ok=41 warn=0 fail=0' "$tmp/strict.out"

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
assert_value dandelion '.spec.placement.vmid' 105
assert_value hawthorn '.spec.placement.template.host' verbena
assert_value myosotis '.spec.placement.clone' full
assert_value snowdrop '.spec.placement.vmid' 111
assert_value snowdrop '.metadata.legacy_names[0]' ubuntu-vm-config
assert_value acacia '.spec.os.distribution' ubuntu
assert_value marigold '.kind' physical
assert_value orchid '.kind' external-device
assert_value poppy '.metadata.lifecycle' retired
assert_value foxglove '.metadata.lifecycle' missing
assert_value seedling '.kind' template
assert_value seedling '.spec.os.release' 13

for host in aster calendula hyacinth camellia clover bellflower fuchsia larkspur carnation; do
  assert_value "$host" '.kind' proxmox-lxc
  assert_value "$host" '.spec.placement.hypervisor' crocus
  assert_value "$host" '.spec.placement.template.host' seedling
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

if rg -n 'hosts/(acacia/provision|aster/(pi-runtime-rsync|pi-task-project|pi-worker|secrets-policy|secrets-manifest)|calendula/(reminderd.env|systemd)|camellia/(Caddyfile|cert-alert|systemd)|clover/(cliproxyapi.config|systemd)|dandelion/(act_runner_config|gitea-backup|gitea-custom|gitea-runner)|hawthorn/gateway\.nix|hyacinth/(bin|hermes-clover|hermes-runtime|plannotator|restic.env|systemd)|mimosa/webserver\.nix|myosotis/dashboards)' \
  "$ROOT" --glob '!.git/**' --glob '!docs/inventory/HOST-SKELETON-CONVERGENCE-2026-07-21.md'; then
  echo 'obsolete host paths remain outside the documented migration evidence' >&2
  exit 1
fi

echo 'remaining fleet normalization tests passed'
