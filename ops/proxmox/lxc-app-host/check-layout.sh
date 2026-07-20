#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: check-layout.sh --host NAME [--full] [--root PATH]

Validate a first-class host scaffold locally. --full also runs the repository
cross-file validator. No remote command is executed.
EOF
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
HOST=""
FULL=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --host) HOST="${2:?missing value for --host}"; shift 2 ;;
    --full) FULL=1; shift ;;
    --root) ROOT="$(cd "${2:?missing value for --root}" && pwd)"; shift 2 ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ ! "$HOST" =~ ^[a-z][a-z0-9-]*$ ]]; then
  echo "Invalid or missing host name: ${HOST:-<empty>}" >&2
  exit 2
fi

HOST_DIR="$ROOT/hosts/$HOST"
INVENTORY="$HOST_DIR/inventory.yaml"
SCHEMA="$ROOT/schemas/host-inventory/v1.schema.json"

for path in \
  "$INVENTORY" \
  "$HOST_DIR/README.md" \
  "$HOST_DIR/runbook.md" \
  "$HOST_DIR/scripts/provision.sh" \
  "$HOST_DIR/scripts/apply.sh" \
  "$HOST_DIR/scripts/check.sh"; do
  [[ -f "$path" ]] || { echo "Missing required host file: $path" >&2; exit 1; }
done

for path in "$HOST_DIR/scripts/provision.sh" "$HOST_DIR/scripts/apply.sh" "$HOST_DIR/scripts/check.sh"; do
  [[ -x "$path" ]] || { echo "Host script is not executable: $path" >&2; exit 1; }
done

command -v yq >/dev/null 2>&1 || { echo "Missing required command: yq" >&2; exit 1; }

if command -v check-jsonschema >/dev/null 2>&1; then
  check-jsonschema --schemafile "$SCHEMA" "$INVENTORY"
elif command -v uvx >/dev/null 2>&1; then
  uvx check-jsonschema --schemafile "$SCHEMA" "$INVENTORY"
else
  echo "Missing check-jsonschema or uvx" >&2
  exit 1
fi

inventory_name="$(yq -r '.metadata.name' "$INVENTORY")"
[[ "$inventory_name" == "$HOST" ]] || {
  echo "metadata.name=$inventory_name does not match folder $HOST" >&2
  exit 1
}

while IFS= read -r source; do
  [[ -n "$source" && "$source" != "null" ]] || continue
  [[ -e "$HOST_DIR/$source" ]] || {
    echo "Missing workload source declared by inventory: $HOST_DIR/$source" >&2
    exit 1
  }
done < <(yq -r '.spec.workloads[].source' "$INVENTORY")

if grep -R -E '(PASSWORD|TOKEN|SECRET)=([^<{[:space:]]|$)|PRIVATE KEY|BEGIN .* KEY' "$HOST_DIR" >/dev/null; then
  echo "Potential secret-looking material found under $HOST_DIR" >&2
  exit 1
fi

if [[ "$FULL" -eq 1 ]]; then
  python3 "$ROOT/scripts/inventory/validate-host-inventory.py" --root "$ROOT" --schema "$SCHEMA"
fi

printf 'Host scaffold layout OK: %s\n' "$HOST"
