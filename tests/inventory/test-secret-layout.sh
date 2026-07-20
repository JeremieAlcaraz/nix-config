#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MIGRATE="$ROOT/scripts/secrets/migrate-host-secrets.py"
QEMU="$ROOT/ops/proxmox/qemu-host/scaffold.sh"
SCHEMA="$ROOT/schemas/host-inventory/v1.schema.json"

fail() { echo "secret layout test failed: $*" >&2; exit 1; }

for path in "$ROOT/secrets"/*; do
  [[ -e "$path" ]] || continue
  case "$(basename "$path")" in
    README.md|common.yaml) ;;
    *) fail "unexpected root secret entry: ${path#$ROOT/}" ;;
  esac
done

manifests=()
while IFS= read -r relative; do
  [[ -n "$relative" ]] && manifests+=("$relative")
done < <(git -C "$ROOT" ls-files 'hosts/*/secrets/*.yaml' 'hosts/*/services/*/secrets/*.yaml' | sort)
((${#manifests[@]} > 0)) || fail "no colocated encrypted manifests found"
for relative in "${manifests[@]}"; do
  grep -q '^sops:' "$ROOT/$relative" || fail "tracked manifest is not SOPS encrypted: $relative"
  sops --decrypt "$ROOT/$relative" >/dev/null
done
sops --decrypt "$ROOT/secrets/common.yaml" >/dev/null
sops --decrypt "$ROOT/ops/secrets/templates/minimal.yaml" >/dev/null

rules_dir="$(mktemp -d)"
cp "$ROOT/.sops.yaml" "$rules_dir/.sops.yaml"
mkdir -p "$rules_dir/hosts/demo/secrets" "$rules_dir/hosts/demo/services/app/secrets" "$rules_dir/secrets"
printf 'placeholder: value\n' > "$rules_dir/hosts/demo/secrets/demo.yaml"
printf 'placeholder: value\n' > "$rules_dir/hosts/demo/services/app/secrets/app.yaml"
printf 'placeholder: value\n' > "$rules_dir/secrets/common.yaml"
(
  cd "$rules_dir"
  sops --config .sops.yaml --encrypt hosts/demo/secrets/demo.yaml >/dev/null
  sops --config .sops.yaml --encrypt hosts/demo/services/app/secrets/app.yaml >/dev/null
  sops --config .sops.yaml --encrypt secrets/common.yaml >/dev/null
)
rm -rf "$rules_dir"

legacy_pattern='secrets/(acacia|camellia|daisy|dandelion|hawthorn|magnolia|marigold|mimosa|myosotis|orchid|poppy|whitelily)/'
if git -C "$ROOT" grep -nE "$legacy_pattern" -- ':(exclude)_factory/**' >/dev/null; then
  fail "active tracked files still reference a legacy host secret path"
fi

case_dir="$(mktemp -d)"
trap 'rm -rf "$case_dir"' EXIT
mkdir -p "$case_dir/repo/hosts/demo" "$case_dir/repo/secrets/demo"
printf 'sops:\n  mac: ENC[fixture]\n' > "$case_dir/repo/secrets/demo/demo.yaml"
printf '# demo\n' > "$case_dir/repo/secrets/demo/demo.yaml.example"
printf 'manifest: repo://secrets/demo/demo.yaml\n' > "$case_dir/repo/reference.txt"
(
  cd "$case_dir/repo"
  git init -q
  git config user.email test@example.invalid
  git config user.name test
  git add .
  git -c core.hooksPath=/dev/null commit -qm fixture
  "$MIGRATE" --root "$case_dir/repo" --mode dry-run >/dev/null
  [[ -f secrets/demo/demo.yaml ]]
  [[ ! -e hosts/demo/secrets/demo.yaml ]]
  "$MIGRATE" --root "$case_dir/repo" --mode apply >/dev/null
  [[ -f hosts/demo/secrets/demo.yaml ]]
  [[ -f hosts/demo/secrets/demo.yaml.example ]]
  [[ ! -e secrets/demo ]]
  grep -q 'repo://hosts/demo/secrets/demo.yaml' reference.txt
)

mkdir -p "$case_dir/qemu/hosts"
"$QEMU" --root "$case_dir/qemu" --host test-vm --vmid 140 --hypervisor muscari --mode dry-run >/dev/null
[[ ! -e "$case_dir/qemu/hosts/test-vm" ]]
"$QEMU" --root "$case_dir/qemu" --host test-vm --vmid 140 --hypervisor muscari --mode apply >/dev/null
[[ -f "$case_dir/qemu/hosts/test-vm/secrets/test-vm.yaml.example" ]]
[[ ! -e "$case_dir/qemu/hosts/test-vm/secrets/test-vm.yaml" ]]
if command -v check-jsonschema >/dev/null 2>&1; then
  check-jsonschema --schemafile "$SCHEMA" "$case_dir/qemu/hosts/test-vm/inventory.yaml" >/dev/null
else
  uvx check-jsonschema --schemafile "$SCHEMA" "$case_dir/qemu/hosts/test-vm/inventory.yaml" >/dev/null
fi
PATH="$case_dir/fake:$PATH" "$case_dir/qemu/hosts/test-vm/scripts/provision.sh" dry-run >/dev/null
if "$case_dir/qemu/hosts/test-vm/scripts/provision.sh" apply >/dev/null 2>&1; then
  fail "generated QEMU provision apply unexpectedly succeeded"
fi

printf 'secret layout tests: colocation, SOPS decrypt, migration dry-run and CT/VM templates passed\n'
