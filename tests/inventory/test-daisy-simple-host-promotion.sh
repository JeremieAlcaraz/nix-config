#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
RESOLVER="$ROOT/hosts/daisy/scripts/resolve-app-dir.sh"

fail() { echo "Daisy simple host promotion test failed: $*" >&2; exit 1; }

rows=(
  'violet|memos|121|podman|1|1024|512|16'
  'zinnia|inspiration|122|native-systemd|1|1024|512|16'
  'dahlia|imagia|123|native-systemd|1|1024|512|16'
  'peony|brand|124|native-systemd|1|1024|512|16'
  'cosmos|oss|127|native-systemd|2|2048|1024|24'
  'azalea|content|128|native-systemd|1|1024|512|16'
  'lily|documents|129|native-systemd|1|1024|512|16'
  'primrose|cal-worker|131|native-systemd|1|512|512|8'
  'tulip|gitea-large-runner|130|native-systemd|4|12288|1024|96'
)

for row in "${rows[@]}"; do
  IFS='|' read -r host app ctid runtime cores memory swap disk <<<"$row"
  base="$ROOT/hosts/$host"
  service="$base/services/$app"
  [[ -f "$base/inventory.yaml" ]] || fail "missing inventory for $host"
  [[ -f "$base/README.md" && -f "$base/runbook.md" ]] || fail "missing host docs for $host"
  [[ -d "$service" ]] || fail "missing service $host/$app"
  [[ -f "$base/secrets/$host.yaml.example" ]] || fail "missing host secret example for $host"
  [[ ! -e "$base/secrets/$host.yaml" ]] || fail "unexpected generated encrypted manifest for $host"
  if find "$service/secrets" -maxdepth 1 -type f -name '*.yaml' 2>/dev/null | grep -q .; then
    fail "unexpected generated workload manifest for $host/$app"
  fi
  [[ "$(yq -r '.api_version' "$base/inventory.yaml")" == 'infra.jeremiealcaraz.com/v1' ]]
  [[ "$(yq -r '.metadata.name' "$base/inventory.yaml")" == "$host" ]]
  [[ "$(yq -r '.spec.placement.hypervisor' "$base/inventory.yaml")" == 'daisy' ]]
  [[ "$(yq -r '.spec.placement.ctid' "$base/inventory.yaml")" == "$ctid" ]]
  [[ "$(yq -r '.spec.resources.cores' "$base/inventory.yaml")" == "$cores" ]]
  [[ "$(yq -r '.spec.resources.memory_mb' "$base/inventory.yaml")" == "$memory" ]]
  [[ "$(yq -r '.spec.resources.swap_mb' "$base/inventory.yaml")" == "$swap" ]]
  [[ "$(yq -r '.spec.resources.disk_gb' "$base/inventory.yaml")" == "$disk" ]]
  [[ "$(yq -r '.spec.workloads[0].name' "$base/inventory.yaml")" == "$app" ]]
  [[ "$(yq -r '.spec.workloads[0].source' "$base/inventory.yaml")" == "services/$app" ]]
  [[ "$(yq -r '.spec.workloads[0].runtime' "$base/inventory.yaml")" == "$runtime" ]]
  [[ "$(yq -r '.spec.management.provisioning.provider' "$base/inventory.yaml")" == 'pve-ct-provider' ]]
  if grep -q 'INFRA_PLACEHOLDER' "$base/scripts/provision.sh" "$base/scripts/apply.sh"; then
    fail "active management entrypoint still contains a scaffold placeholder for $host"
  fi
  [[ "$($RESOLVER "$app" "$host")" == "$service" ]]
  [[ "$($RESOLVER "$app")" == "$service" ]]
  for script in "$base/scripts/provision.sh" "$base/scripts/apply.sh" "$base/scripts/check.sh"; do
    [[ -x "$script" ]] || fail "missing executable ${script#"$ROOT"/}"
    bash -n "$script"
  done
  "$base/scripts/apply.sh" dry-run >/dev/null
  if [[ "$app" != 'gitea-large-runner' ]]; then
    (cd "$ROOT" && just daisy-app-check "$app" >/dev/null) || fail "legacy local check failed for $app"
  fi
done

if "$RESOLVER" memos zinnia >/dev/null 2>&1; then
  fail "resolver accepted a workload/host mismatch"
fi

for app in memos inspiration imagia brand oss content documents cal-worker; do
  [[ ! -e "$ROOT/hosts/daisy/apps/$app" ]] || fail "legacy app directory remains: $app"
done
[[ ! -e "$ROOT/hosts/daisy/runners/gitea-large-runner" ]] || fail "legacy runner directory remains"

[[ "$(yq -r '.api_version' "$ROOT/hosts/daisy/inventory.yaml")" == 'infra.jeremiealcaraz.com/v1' ]] || fail "Daisy inventory is not v1"
[[ "$(yq -r '.kind' "$ROOT/hosts/daisy/inventory.yaml")" == 'proxmox-node' ]] || fail "Daisy inventory is not a Proxmox node"
[[ "$(yq -r '.spec.workloads // [] | length' "$ROOT/hosts/daisy/inventory.yaml")" == 0 ]] || fail "Daisy inventory still owns workload declarations"

active_paths=(
  "$ROOT/justfile"
  "$ROOT/hosts/daisy/inventory.yaml"
  "$ROOT/hosts/daisy/apps/README.md"
  "$ROOT/hosts/daisy/runbook.md"
  "$ROOT/hosts/daisy/scripts"
  "$ROOT/hosts/violet" "$ROOT/hosts/zinnia" "$ROOT/hosts/dahlia"
  "$ROOT/hosts/peony" "$ROOT/hosts/cosmos" "$ROOT/hosts/azalea"
  "$ROOT/hosts/lily" "$ROOT/hosts/primrose" "$ROOT/hosts/tulip"
)
if rg -n 'hosts/daisy/apps/(memos|inspiration|imagia|brand|oss|content|documents|cal-worker)|hosts/daisy/runners/gitea-large-runner' "${active_paths[@]}" >/dev/null; then
  fail "active declaration still references a promoted legacy path"
fi

# The runner template must remain a placeholder and must not trip secret scanners.
grep -Fq 'GITEA_RUNNER_REGISTRATION_TOKEN=<SOPS>' "$ROOT/hosts/tulip/services/gitea-large-runner/runner.env.template"
if grep -R -E '(PASSWORD|TOKEN|SECRET)=([^<{[:space:]]|$)|PRIVATE KEY|BEGIN .* KEY' "$ROOT/hosts/tulip" >/dev/null; then
  fail "Tulip declaration contains secret-looking material"
fi

printf 'Daisy simple host promotion tests: 9 v1 hosts, resolvers, aliases and dry-runs passed\n'
