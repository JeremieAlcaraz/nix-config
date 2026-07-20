#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOST="$ROOT/hosts/anemone"

fail() { echo "anemone promotion test failed: $*" >&2; exit 1; }

[[ ! -e "$ROOT/hosts/daisy/apps/mimifit" ]] || fail "legacy nested MimiFit directory still exists"

for path in \
  "$HOST/inventory.yaml" \
  "$HOST/README.md" \
  "$HOST/runbook.md" \
  "$HOST/scripts/provision.sh" \
  "$HOST/scripts/apply.sh" \
  "$HOST/scripts/check.sh" \
  "$HOST/services/mimifit/README.md" \
  "$HOST/services/mimifit/backup/README.md"; do
  [[ -f "$path" ]] || fail "missing ${path#$ROOT/}"
done

for path in "$HOST/scripts/provision.sh" "$HOST/scripts/apply.sh" "$HOST/scripts/check.sh"; do
  [[ -x "$path" ]] || fail "script is not executable: ${path#$ROOT/}"
  bash -n "$path"
done

if find "$HOST/services" -name inventory.yaml -print -quit | grep -q .; then
  fail "service directory contains a nested host inventory"
fi

[[ "$(yq -r '.api_version' "$HOST/inventory.yaml")" == "infra.jeremiealcaraz.com/v1" ]]
[[ "$(yq -r '.metadata.name' "$HOST/inventory.yaml")" == "anemone" ]]
[[ "$(yq -r '.spec.placement.hypervisor' "$HOST/inventory.yaml")" == "daisy" ]]
[[ "$(yq -r '.spec.placement.ctid' "$HOST/inventory.yaml")" == "132" ]]
[[ "$(yq -r '.spec.workloads[0].source' "$HOST/inventory.yaml")" == "services/mimifit" ]]
[[ "$(yq -r '.spec.workloads[0].runtime' "$HOST/inventory.yaml")" == "native-systemd" ]]
[[ "$(yq -r '.spec.notion.page_id' "$HOST/inventory.yaml")" == "3a345368-aa31-8173-a17a-cdbaa97bee3b" ]]

summary="$(cd "$ROOT" && just --summary)"
for recipe in anemone-provision anemone-apply anemone-check daisy-mimifit-provision daisy-mimifit-host-check; do
  grep -qw "$recipe" <<<"$summary" || fail "missing just recipe $recipe"
done

fake_bin="$(mktemp -d)"
trap 'rm -rf "$fake_bin"' EXIT
for command in ssh tailscale; do
  cat > "$fake_bin/$command" <<'EOF'
#!/usr/bin/env bash
echo "remote command executed during dry-run: $0 $*" >&2
exit 97
EOF
  chmod +x "$fake_bin/$command"
done

PATH="$fake_bin:$PATH" "$HOST/scripts/provision.sh" dry-run >/dev/null
PATH="$fake_bin:$PATH" "$HOST/scripts/apply.sh" dry-run >/dev/null
(
  cd "$ROOT"
  PATH="$fake_bin:$PATH" just anemone-provision >/dev/null
  PATH="$fake_bin:$PATH" just daisy-mimifit-provision >/dev/null
)

if "$HOST/scripts/apply.sh" apply >/dev/null 2>&1; then
  fail "unimplemented MimiFit apply unexpectedly succeeded"
fi

if rg -n 'hosts/daisy/apps/mimifit|daisy/apps/mimifit' \
  "$ROOT/justfile" "$ROOT/hosts/anemone" "$ROOT/hosts/daisy/inventory.yaml" "$ROOT/hosts/daisy/apps/README.md" >/dev/null; then
  fail "active declarations still reference the legacy MimiFit path"
fi

grep -Fq 'Docker, Podman, containerd' "$HOST/README.md" || fail "OCI runtime boundary is not documented"
grep -Fq 'Git revert' "$HOST/runbook.md" || fail "repository-only rollback is not documented"

printf 'anemone promotion tests: host layout, aliases and dry-run isolation passed\n'
