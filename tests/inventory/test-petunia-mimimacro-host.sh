#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOST="$ROOT/hosts/petunia"
INVENTORY="$HOST/inventory.yaml"
fail() { echo "petunia host test failed: $*" >&2; exit 1; }

[[ -f "$INVENTORY" ]] || fail 'inventory missing'
[[ "$(yq -r '.api_version' "$INVENTORY")" == infra.jeremiealcaraz.com/v1 ]] || fail 'wrong inventory API'
[[ "$(yq -r '.metadata.name' "$INVENTORY")" == petunia ]] || fail 'wrong host identity'
[[ "$(yq -r '.metadata.environment' "$INVENTORY")" == production ]] || fail 'wrong environment'
[[ "$(yq -r '.spec.placement.hypervisor' "$INVENTORY")" == daisy ]] || fail 'wrong hypervisor'
[[ "$(yq -r '.spec.placement.ctid' "$INVENTORY")" == 160 ]] || fail 'wrong CTID'
[[ "$(yq -r '.spec.placement.storage' "$INVENTORY")" == local-zfs ]] || fail 'wrong storage'
[[ "$(yq -r '.spec.resources.cores' "$INVENTORY")" == 2 ]] || fail 'wrong core count'
[[ "$(yq -r '.spec.resources.memory_mb' "$INVENTORY")" == 2048 ]] || fail 'wrong memory'
[[ "$(yq -r '.spec.resources.swap_mb' "$INVENTORY")" == 1024 ]] || fail 'wrong swap'
[[ "$(yq -r '.spec.resources.disk_gb' "$INVENTORY")" == 16 ]] || fail 'wrong disk'
[[ "$(yq -r '.spec.lxc.unprivileged' "$INVENTORY")" == true ]] || fail 'must be unprivileged'
[[ "$(yq -r '.spec.lxc.features.nesting' "$INVENTORY")" == true ]] || fail 'nesting missing'
[[ "$(yq -r '.spec.lxc.devices.tun' "$INVENTORY")" == true ]] || fail 'TUN missing'
[[ "$(yq -r '.spec.lxc.onboot' "$INVENTORY")" == true ]] || fail 'onboot must be enabled'
[[ "$(yq -r '.spec.lxc.protection' "$INVENTORY")" == false ]] || fail 'protection must remain false'
[[ "$(yq -r '.spec.backup.required' "$INVENTORY")" == true ]] || fail 'backup must be required'
[[ "$(yq -r '.spec.backup.configured' "$INVENTORY")" == true ]] || fail 'certified backup must be configured'
[[ "$(yq -r '.spec.backup.strategy' "$INVENTORY")" == restic ]] || fail 'backup strategy missing'
[[ "$(yq -r '.spec.secrets.required' "$INVENTORY")" == true ]] || fail 'secret boundary missing'
[[ "$(yq -r '.spec.secrets.provider' "$INVENTORY")" == sops ]] || fail 'SOPS secret boundary missing'
[[ "$(yq -r '.spec.management.reconstruction.restore_required' "$INVENTORY")" == true ]] || fail 'restore must be required'
yq -e '.spec.workloads[0].data_paths[] | select(. == "/var/lib/mimimacro")' "$INVENTORY" >/dev/null || fail 'state path missing'

for script in scripts/provision.sh scripts/apply.sh scripts/check.sh scripts/trust-ssh-host-key.sh services/mimimacro/install-token.sh services/mimimacro/migrate-state.sh services/mimimacro/deploy-runtime.sh services/mimimacro/apply-runtime.sh services/mimimacro/check-runtime.sh services/mimimacro/check-continuity.sh services/mimimacro/run-continuity-check.sh services/mimimacro/check-publication.sh services/mimimacro/cutover-private.sh services/mimimacro/prepare-backup.sh services/mimimacro/backup/apply.sh services/mimimacro/backup/initialize.sh services/mimimacro/backup/backup-now.sh services/mimimacro/backup/restore-smoke.sh services/mimimacro/backup/check.sh services/mimimacro/migration/decommission-heather.sh; do
  [[ -x "$HOST/$script" ]] || fail "$script is not executable"
  ! grep -q 'INFRA_PLACEHOLDER' "$HOST/$script" || fail "$script is still a placeholder"
done

provision_plan="$("$HOST/scripts/provision.sh" dry-run)"
[[ "$provision_plan" == *'daisy / CT 160'* ]] || fail 'provision dry-run does not target CT 160'
apply_plan="$("$HOST/scripts/apply.sh" dry-run)"
[[ "$apply_plan" == *'MIMIMACRO-TOKEN-PETUNIA'* ]] || fail 'token approval boundary missing'
[[ "$apply_plan" == *'MIMIMACRO-STATE-PETUNIA'* ]] || fail 'state approval boundary missing'
[[ "$apply_plan" == *'MIMIMACRO-RUNTIME-PETUNIA'* ]] || fail 'runtime approval boundary missing'
continuity_plan="$("$HOST/services/mimimacro/run-continuity-check.sh" dry-run)"
[[ "$continuity_plan" == *'MIMIMACRO-CONTINUITY-PETUNIA'* ]] || fail 'continuity approval boundary missing'
grep -Fq 'destinations streamed separately without local persistence' "$HOST/services/mimimacro/migrate-state.sh" || fail 'destination credential boundary missing'
grep -Fq 'LoadCredential=api-token:/etc/mimimacro/api-token' "$HOST/services/mimimacro/mimimacro.service" || fail 'systemd credential boundary missing'
grep -Fq 'MM_API_HOST=127.0.0.1' "$HOST/services/mimimacro/runtime.env" || fail 'loopback binding missing'
grep -Fq 'services/mimimacro/backup/check.sh' "$HOST/scripts/check.sh" || fail 'certified backup missing from host check'
grep -Fq 'm.get("replayed") is True' "$HOST/services/mimimacro/check-continuity.sh" || fail 'idempotence continuity check missing'
service=$(jq -ec '[.services[] | select(.name == "mimimacro")] | if length == 1 then .[0] else error("expected one service") end' "$ROOT/ops/tailscale/services.json")
[[ "$(jq -r .host <<<"$service")" == root@petunia ]] || fail 'stable service owner must be Petunia'
grep -Fq 'drain svc:mimimacro' "$HOST/services/mimimacro/cutover-private.sh" || fail 'single-owner drain missing'
grep -Fq 'check-publication.sh' "$HOST/services/mimimacro/cutover-private.sh" || fail 'post-cutover publication check missing'
grep -Fq 'systemctl is-active --quiet mimihome.service' "$HOST/services/mimimacro/migration/decommission-heather.sh" || fail 'MimiHome preservation check missing'
[[ ! -e "$ROOT/hosts/heather/services/mimimacro" ]] || fail 'temporary Heather declaration still exists'

find "$HOST" -type f \( -name 'api-token' -o -path '*/destinations/*.json' \) -print -quit | grep -q . && fail 'runtime credential found in Git declaration'
printf '%s\n' 'petunia MimiMacro host declaration and dry-run boundaries passed'
