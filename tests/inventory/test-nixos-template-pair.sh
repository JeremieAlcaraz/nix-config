#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CHECKER="$ROOT/ops/proxmox/nixos-template-pair/check.py"
IDENTITY_CHECKER="$ROOT/ops/proxmox/nixos-template-pair/check-guest-identity.sh"
NORMALIZER="$ROOT/ops/proxmox/nixos-template-pair/normalize.sh"
FIXTURES="$ROOT/tests/inventory/fixtures/nixos-template-pair"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

"$CHECKER" --root "$ROOT" --fixture-dir "$FIXTURES" >"$tmp/desired.out"
grep -q 'OK edelweiss' "$tmp/desired.out"
grep -q 'OK verbena' "$tmp/desired.out"

cp "$FIXTURES/edelweiss.json" "$tmp/edelweiss.json"
cp "$FIXTURES/verbena-drift.json" "$tmp/verbena.json"
if "$CHECKER" --root "$ROOT" --fixture-dir "$tmp" >"$tmp/drift.out" 2>"$tmp/drift.err"; then
  echo "expected drift fixture to fail" >&2
  exit 1
fi
grep -q 'DRIFT verbena: name:' "$tmp/drift.err"
grep -q 'DRIFT verbena: boot:' "$tmp/drift.err"
grep -q 'DRIFT verbena: ide2:' "$tmp/drift.err"
grep -q 'DRIFT verbena: net0.link_down:' "$tmp/drift.err"

mkdir "$tmp/bin"
printf '#!/usr/bin/env bash\nexit 99\n' >"$tmp/bin/ssh"
chmod +x "$tmp/bin/ssh"
for host in edelweiss verbena; do
  PATH="$tmp/bin:$PATH" "$NORMALIZER" --host "$host" dry-run >"$tmp/$host.plan"
  grep -q 'DRY RUN: no SSH' "$tmp/$host.plan"
  grep -q 'network guard:  link_down=1' "$tmp/$host.plan"
  if PATH="$tmp/bin:$PATH" "$NORMALIZER" --host "$host" apply >"$tmp/$host.apply" 2>&1; then
    echo "expected unconfirmed apply to fail for $host" >&2
    exit 1
  fi
  grep -q "refusing apply: repeat with --confirm $host" "$tmp/$host.apply"
done

for host in edelweiss verbena; do
  uvx check-jsonschema --schemafile "$ROOT/schemas/host-inventory/v1.schema.json" \
    "$ROOT/hosts/$host/inventory.yaml" >/dev/null
  test "$(yq -r '.metadata.name' "$ROOT/hosts/$host/inventory.yaml")" = "$host"
  test "$(yq -r '.spec.identity.hostname' "$ROOT/hosts/$host/inventory.yaml")" = "$host"
done

test "$(yq -r '.spec.placement.vmid' "$ROOT/hosts/edelweiss/inventory.yaml")" = 101
test "$(yq -r '.spec.placement.vmid' "$ROOT/hosts/verbena/inventory.yaml")" = 104
bash -n "$IDENTITY_CHECKER"
test -x "$IDENTITY_CHECKER"
for fixture in edelweiss verbena; do
  test "$(jq -r '.net0 | contains("link_down=1")' "$FIXTURES/$fixture.json")" = true
done
for host in edelweiss verbena; do
  grep -q 'check-guest-identity.sh' "$ROOT/hosts/$host/scripts/check.sh"
done
if rg -n '^\s*runtime_name:' "$ROOT/hosts/edelweiss" "$ROOT/hosts/verbena" "$ROOT/schemas/host-inventory/v1.schema.json"; then
  echo "runtime_name alias must not be introduced" >&2
  exit 1
fi

echo "NixOS template pair contract tests passed"
