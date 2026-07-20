#!/usr/bin/env bash
set -euo pipefail

# Render a local acacia.pkrvars.hcl from an encrypted SOPS file.
# Default secret source: hosts/acacia/secrets/acacia.yaml
# Expected keys (YAML):
# acacia:
#   packer:
#     proxmox_url: "https://crocus:8006/api2/json"
#     proxmox_api_token_id: "root@pam!packer"
#     proxmox_api_token_secret: "..."
#     ssh_password: "..." # optional

ROOT_DIR="$(cd "$(dirname "$0")/../../../.." && pwd)"
SECRET_FILE="${1:-$ROOT_DIR/hosts/acacia/secrets/acacia.yaml}"
OUT_FILE="${2:-$ROOT_DIR/hosts/acacia/packer/acacia.pkrvars.hcl}"

if ! command -v sops >/dev/null 2>&1; then
  echo "ERROR: sops is required" >&2
  exit 1
fi
if ! command -v jq >/dev/null 2>&1; then
  echo "ERROR: jq is required" >&2
  exit 1
fi

if [ ! -f "$SECRET_FILE" ]; then
  echo "ERROR: secret file not found: $SECRET_FILE" >&2
  exit 1
fi

json="$(sops -d --output-type json "$SECRET_FILE")"

get_required() {
  local path="$1"
  local value
  value="$(jq -r "$path // empty" <<<"$json")"
  if [ -z "$value" ]; then
    echo "ERROR: missing required key $path in $SECRET_FILE" >&2
    exit 1
  fi
  printf '%s' "$value"
}

proxmox_url="$(get_required '.acacia.packer.proxmox_url')"
proxmox_api_token_id="$(get_required '.acacia.packer.proxmox_api_token_id')"
proxmox_api_token_secret="$(get_required '.acacia.packer.proxmox_api_token_secret')"
ssh_password="$(jq -r '.acacia.packer.ssh_password // "Acacia2026"' <<<"$json")"

cat > "$OUT_FILE" <<EOF
proxmox_url = "${proxmox_url}"
proxmox_api_token_id = "${proxmox_api_token_id}"
proxmox_api_token_secret = "${proxmox_api_token_secret}"

# Optional overrides
ssh_password = "${ssh_password}"
EOF

chmod 600 "$OUT_FILE"
echo "OK: wrote $OUT_FILE from $SECRET_FILE"
