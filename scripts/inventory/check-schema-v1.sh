#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCHEMA="$ROOT_DIR/schemas/host-inventory/v1.schema.json"
EXAMPLES_DIR="$ROOT_DIR/docs/reference/inventory/examples"

for command in uvx yq jq; do
  command -v "$command" >/dev/null 2>&1 || {
    echo "missing required command: $command" >&2
    exit 1
  }
done

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

examples=()
while IFS= read -r example; do
  examples+=("$example")
done < <(find "$EXAMPLES_DIR" -maxdepth 1 -type f -name '*.yaml' | sort)

uvx check-jsonschema --check-metaschema "$SCHEMA"
uvx check-jsonschema --schemafile "$SCHEMA" "${examples[@]}"

yq -o=json "$EXAMPLES_DIR/proxmox-lxc.yaml" > "$tmp_dir/lxc.json"
yq -o=json "$EXAMPLES_DIR/proxmox-qemu.yaml" > "$tmp_dir/qemu.json"
yq -o=json "$EXAMPLES_DIR/physical.yaml" > "$tmp_dir/physical.json"
yq -o=json "$EXAMPLES_DIR/template.yaml" > "$tmp_dir/template.json"
jq 'del(.spec.placement.template) | .spec.placement.os_template = "local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst" | .spec.placement.clone = "none" | .spec.resources.disk_gb = 16' \
  "$tmp_dir/lxc.json" > "$tmp_dir/lxc-ostemplate.json"
uvx check-jsonschema --schemafile "$SCHEMA" "$tmp_dir/lxc-ostemplate.json"
jq '.spec.qemu = {"onboot": true}' "$tmp_dir/qemu.json" > "$tmp_dir/qemu-onboot.json"
uvx check-jsonschema --schemafile "$SCHEMA" "$tmp_dir/qemu-onboot.json"

rejected=0

expect_invalid() {
  local name="$1"
  local base="$2"
  local filter="$3"
  local candidate="$tmp_dir/$name.json"

  jq "$filter" "$base" > "$candidate"
  if uvx check-jsonschema --schemafile "$SCHEMA" "$candidate" >/dev/null 2>&1; then
    echo "expected invalid fixture to be rejected: $name" >&2
    exit 1
  fi
  rejected=$((rejected + 1))
}

expect_invalid repo-root-traversal "$tmp_dir/lxc.json" \
  '.spec.management.check.entrypoint = "repo://../escape.sh"'
expect_invalid repo-nested-traversal "$tmp_dir/lxc.json" \
  '.spec.management.check.entrypoint = "repo://scripts/../escape.sh"'
expect_invalid relative-root-traversal "$tmp_dir/lxc.json" \
  '.spec.management.check.entrypoint = "../escape.sh"'
expect_invalid relative-nested-traversal "$tmp_dir/lxc.json" \
  '.spec.management.check.entrypoint = "scripts/../escape.sh"'
expect_invalid absolute-entrypoint "$tmp_dir/lxc.json" \
  '.spec.management.check.entrypoint = "/tmp/escape.sh"'
expect_invalid nixos-darwin-prefix "$tmp_dir/qemu.json" \
  '.spec.os.configuration.flake_attribute = "darwinConfigurations.marigold"'
expect_invalid nixos-darwin-family "$tmp_dir/qemu.json" \
  '.spec.os.family = "darwin" | .spec.os.distribution = "macos"'
expect_invalid darwin-nixos-prefix "$tmp_dir/physical.json" \
  '.spec.os.configuration.flake_attribute = "nixosConfigurations.magnolia"'
expect_invalid darwin-linux-family "$tmp_dir/physical.json" \
  '.spec.os.family = "linux" | .spec.os.distribution = "nixos"'
expect_invalid tailscale-access-without-name "$tmp_dir/lxc.json" \
  'del(.spec.identity.tailscale_name)'
expect_invalid active-template-environment "$tmp_dir/template.json" \
  '.metadata.environment = "production"'
expect_invalid mutating-check "$tmp_dir/lxc.json" \
  '.spec.management.check.read_only = false'
expect_invalid shell-env-command "$tmp_dir/lxc.json" \
  '.spec.management.apply.command = "TOKEN=secret just anemone-apply"'
expect_invalid lxc-without-ctid "$tmp_dir/lxc.json" \
  'del(.spec.placement.ctid)'
expect_invalid lxc-without-runtime-config "$tmp_dir/lxc.json" \
  'del(.spec.lxc)'
expect_invalid qemu-with-lxc-config "$tmp_dir/qemu.json" \
  '.spec.lxc = {"unprivileged": true, "features": {"nesting": true}, "devices": {"tun": true}, "network": {"bridge": "vmbr0", "ipv4": "dhcp"}, "onboot": false, "protection": false, "tags": ["invalid"]}'
expect_invalid lxc-with-qemu-config "$tmp_dir/lxc.json" \
  '.spec.qemu = {"onboot": true}'
expect_invalid qemu-onboot-not-boolean "$tmp_dir/qemu.json" \
  '.spec.qemu = {"onboot": "true"}'
expect_invalid qemu-config-unknown-field "$tmp_dir/qemu.json" \
  '.spec.qemu = {"onboot": true, "arbitrary": true}'
expect_invalid os-template-with-clone "$tmp_dir/lxc.json" \
  'del(.spec.placement.template) | .spec.placement.os_template = "local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst" | .spec.placement.clone = "full"'
expect_invalid invalid-lxc-expected-state "$tmp_dir/lxc.json" \
  '.spec.lxc.expected_state = "paused"'
expect_invalid runtime-env-readme-manifest "$tmp_dir/lxc.json" \
  '.spec.secrets.provider = "runtime-env" | .spec.secrets.manifest = "services/mimifit/secrets/README.md" | .spec.secrets.documentation = "services/mimifit/secrets/README.md"'
expect_invalid sops-example-manifest "$tmp_dir/lxc.json" \
  '.spec.secrets.manifest = "services/mimifit/secrets/mimifit.yaml.example"'
expect_invalid none-with-documentation "$tmp_dir/lxc.json" \
  '.spec.secrets = {"required": false, "provider": "none", "documentation": "README.md"}'
# Several secret providers (infra#935): the list form is valid.
jq '.spec.secrets = {"required": true, "providers": [{"provider": "sops", "manifest": "services/mimifit/secrets/mimifit.yaml"}, {"provider": "one-password", "manifest": "services/mimifit/.env.tpl"}]}' \
  "$tmp_dir/lxc.json" > "$tmp_dir/lxc-providers.json"
uvx check-jsonschema --schemafile "$SCHEMA" "$tmp_dir/lxc-providers.json"
expect_invalid providers-missing-manifest "$tmp_dir/lxc-providers.json" \
  'del(.spec.secrets.providers[1].manifest)'
expect_invalid providers-one-password-not-template "$tmp_dir/lxc-providers.json" \
  '.spec.secrets.providers[1].manifest = "services/mimifit/secrets/mimifit.yaml.example"'
expect_invalid providers-sops-example "$tmp_dir/lxc-providers.json" \
  '.spec.secrets.providers[0].manifest = "services/mimifit/secrets/mimifit.yaml.example"'
expect_invalid providers-runtime-env-without-documentation "$tmp_dir/lxc-providers.json" \
  '.spec.secrets.providers[1] = {"provider": "runtime-env", "manifest": "services/mimifit/secrets/mimifit.yaml.example"}'
expect_invalid providers-none-entry "$tmp_dir/lxc-providers.json" \
  '.spec.secrets.providers[1] = {"provider": "none", "manifest": "services/mimifit/.env.tpl"}'
expect_invalid providers-empty "$tmp_dir/lxc-providers.json" \
  '.spec.secrets.providers = []'
expect_invalid providers-mixed-with-provider "$tmp_dir/lxc-providers.json" \
  '.spec.secrets.provider = "sops"'
expect_invalid providers-mixed-with-manifest "$tmp_dir/lxc-providers.json" \
  '.spec.secrets.manifest = "services/mimifit/secrets/mimifit.yaml"'
expect_invalid providers-not-required "$tmp_dir/lxc-providers.json" \
  '.spec.secrets.required = false'
expect_invalid secrets-without-provider "$tmp_dir/lxc.json" \
  '.spec.secrets = {"required": true, "manifest": "services/mimifit/secrets/mimifit.yaml"}'
expect_invalid one-password-yaml-example "$tmp_dir/lxc.json" \
  '.spec.secrets = {"required": true, "provider": "one-password", "manifest": "services/mimifit/secrets/mimifit.yaml.example", "documentation": "README.md"}'
expect_invalid null-notion-page-id "$tmp_dir/lxc.json" \
  '.spec.notion.page_id = "00000000-0000-0000-0000-000000000000"'

printf 'host inventory schema v1: %d positive examples valid, %d negative cases rejected\n' \
  "${#examples[@]}" "$rejected"
