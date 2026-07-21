#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCAFFOLD="$ROOT/ops/proxmox/lxc-app-host/scaffold.sh"
MIGRATE="$ROOT/ops/proxmox/lxc-app-host/migrate-daisy-app.sh"
CHECK="$ROOT/ops/proxmox/lxc-app-host/check-layout.sh"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$tmp/schemas/host-inventory" "$tmp/hosts/daisy/apps/mimifit"
cp "$ROOT/schemas/host-inventory/v1.schema.json" "$tmp/schemas/host-inventory/v1.schema.json"
printf '# MimiFit fixture\n' > "$tmp/hosts/daisy/apps/mimifit/README.md"
printf '#!/usr/bin/env bash\nexit 0\n' > "$tmp/hosts/daisy/apps/mimifit/check.sh"
chmod +x "$tmp/hosts/daisy/apps/mimifit/check.sh"

"$SCAFFOLD" \
  --root "$tmp" \
  --host anemone \
  --workload mimifit \
  --ctid 132 \
  --hypervisor daisy \
  --port 8090 \
  --service empty \
  --mode dry-run >/dev/null
[[ ! -e "$tmp/hosts/anemone" ]]

"$SCAFFOLD" \
  --root "$tmp" \
  --host anemone \
  --workload mimifit \
  --ctid 132 \
  --hypervisor daisy \
  --port 8090 \
  --service empty \
  --mode apply >/dev/null

[[ -f "$tmp/hosts/anemone/inventory.yaml" ]]
[[ -x "$tmp/hosts/anemone/scripts/provision.sh" ]]
grep -q 'INFRA_PLACEHOLDER: provisioning' "$tmp/hosts/anemone/scripts/provision.sh"
grep -q 'INFRA_PLACEHOLDER: apply' "$tmp/hosts/anemone/scripts/apply.sh"
[[ -f "$tmp/hosts/anemone/secrets/anemone.yaml.example" ]]
[[ ! -e "$tmp/hosts/anemone/secrets/anemone.yaml" ]]
[[ ! -e "$tmp/hosts/anemone/services/mimifit" ]]

"$MIGRATE" --root "$tmp" --host anemone --app mimifit --mode dry-run >/dev/null
[[ -d "$tmp/hosts/daisy/apps/mimifit" ]]
[[ ! -e "$tmp/hosts/anemone/services/mimifit" ]]

"$MIGRATE" --root "$tmp" --host anemone --app mimifit --mode apply >/dev/null
[[ ! -e "$tmp/hosts/daisy/apps/mimifit" ]]
[[ -d "$tmp/hosts/anemone/services/mimifit" ]]

"$CHECK" --root "$tmp" --host anemone >/dev/null
"$tmp/hosts/anemone/scripts/provision.sh" dry-run >/dev/null
"$tmp/hosts/anemone/scripts/apply.sh" dry-run >/dev/null
if "$tmp/hosts/anemone/scripts/provision.sh" apply >/dev/null 2>&1; then
  echo "placeholder provisioning unexpectedly allowed apply" >&2
  exit 1
fi
if "$tmp/hosts/anemone/scripts/apply.sh" apply >/dev/null 2>&1; then
  echo "placeholder convergence unexpectedly allowed apply" >&2
  exit 1
fi

"$SCAFFOLD" \
  --root "$tmp" \
  --host violet \
  --workload memos \
  --ctid 121 \
  --hypervisor daisy \
  --port 5230 \
  --service template \
  --mode apply >/dev/null
"$CHECK" --root "$tmp" --host violet >/dev/null
[[ -f "$tmp/hosts/violet/secrets/violet.yaml.example" ]]
[[ -f "$tmp/hosts/violet/services/memos/secrets/memos.yaml.example" ]]
[[ ! -e "$tmp/hosts/violet/secrets/violet.yaml" ]]
[[ ! -e "$tmp/hosts/violet/services/memos/secrets/memos.yaml" ]]

mkdir -p "$tmp/hosts/daisy/apps/secretapp"
printf 'do-not-move\n' > "$tmp/hosts/daisy/apps/secretapp/.env"
"$SCAFFOLD" \
  --root "$tmp" \
  --host rose \
  --workload secretapp \
  --ctid 140 \
  --hypervisor daisy \
  --port 8081 \
  --service empty \
  --mode apply >/dev/null
if "$MIGRATE" --root "$tmp" --host rose --app secretapp --mode apply >/dev/null 2>&1; then
  echo "migration unexpectedly moved a runtime secret" >&2
  exit 1
fi
[[ -f "$tmp/hosts/daisy/apps/secretapp/.env" ]]
[[ ! -e "$tmp/hosts/rose/services/secretapp" ]]

[[ -L "$ROOT/hosts/daisy/apps/_template/README.md" ]]
[[ -L "$ROOT/hosts/daisy/apps/_shared/wait-tailscale-dns.sh" ]]
[[ "$(readlink "$ROOT/hosts/daisy/apps/_template/README.md")" == *"ops/proxmox/lxc-app-host/templates/service/README.md" ]]
[[ "$(readlink "$ROOT/hosts/daisy/apps/_shared/wait-tailscale-dns.sh")" == *"ops/proxmox/lxc-app-host/shared/wait-tailscale-dns.sh" ]]

grep -q 'ops/proxmox/lxc-app-host/shared' "$ROOT/hosts/daisy/scripts/app-native-node-deploy.sh"
grep -q 'ops/proxmox/lxc-app-host/shared' "$ROOT/hosts/daisy/scripts/content-native-kiwifs-deploy.sh"

printf 'lxc host tooling tests: dry-run, local scaffold, local move and compatibility paths passed\n'
