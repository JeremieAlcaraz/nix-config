#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: validate-sops-recovery.sh --key-file PATH [options]

Validate that an explicitly supplied age identity can decrypt the repository's
complete SOPS inventory from a clean HOME without printing secret values.

Options:
  --key-file PATH       Temporary recovered age identity file (required)
  --root PATH           Repository or fixture root (default: repository root)
  --secrets-dir PATH    Encrypted YAML directory (default: ROOT/secrets)
  --expected-count N    Required encrypted YAML count (default: 14)
  --recipient AGE1...   Expected public recipient (default: &shared in .sops.yaml)
EOF
}

ROOT=""
SECRETS_DIR=""
KEY_FILE=""
EXPECTED_COUNT=14
EXPECTED_RECIPIENT=""

while (($# > 0)); do
  case "$1" in
    --key-file) KEY_FILE="${2:?missing value for --key-file}"; shift 2 ;;
    --root) ROOT="${2:?missing value for --root}"; shift 2 ;;
    --secrets-dir) SECRETS_DIR="${2:?missing value for --secrets-dir}"; shift 2 ;;
    --expected-count) EXPECTED_COUNT="${2:?missing value for --expected-count}"; shift 2 ;;
    --recipient) EXPECTED_RECIPIENT="${2:?missing value for --recipient}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ -z "$ROOT" ]]; then
  ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
else
  ROOT="$(cd "$ROOT" && pwd)"
fi
SECRETS_DIR="${SECRETS_DIR:-$ROOT/secrets}"

[[ -n "$KEY_FILE" ]] || { echo "--key-file is required" >&2; exit 2; }
[[ -f "$KEY_FILE" ]] || { echo "key file does not exist" >&2; exit 2; }
[[ "$EXPECTED_COUNT" =~ ^[1-9][0-9]*$ ]] || { echo "expected count must be a positive integer" >&2; exit 2; }
[[ -d "$SECRETS_DIR" ]] || { echo "secrets directory does not exist" >&2; exit 2; }
command -v age-keygen >/dev/null || { echo "age-keygen is required" >&2; exit 2; }
command -v sops >/dev/null || { echo "sops is required" >&2; exit 2; }

key_mode=""
if stat -f '%Lp' "$KEY_FILE" >/dev/null 2>&1; then
  key_mode="$(stat -f '%Lp' "$KEY_FILE")"
else
  key_mode="$(stat -c '%a' "$KEY_FILE")"
fi
[[ "$key_mode" == "600" || "$key_mode" == "400" ]] || {
  echo "key file permissions must be 0600 or 0400, got $key_mode" >&2
  exit 2
}

if [[ -z "$EXPECTED_RECIPIENT" ]]; then
  EXPECTED_RECIPIENT="$(sed -nE 's/.*&shared[[:space:]]+(age1[[:alnum:]]+).*/\1/p' "$ROOT/.sops.yaml" | head -1)"
fi
[[ "$EXPECTED_RECIPIENT" =~ ^age1[[:alnum:]]+$ ]] || {
  echo "could not determine expected age recipient" >&2
  exit 2
}

ACTUAL_RECIPIENT="$(age-keygen -y "$KEY_FILE")"
[[ "$ACTUAL_RECIPIENT" == "$EXPECTED_RECIPIENT" ]] || {
  echo "recovered age identity does not match the configured recipient" >&2
  exit 1
}

declare -a SECRET_FILES=()
while IFS= read -r -d '' file; do
  SECRET_FILES+=("$file")
done < <(find "$SECRETS_DIR" -type f -name '*.yaml' -print0 | sort -z)

[[ ${#SECRET_FILES[@]} -eq "$EXPECTED_COUNT" ]] || {
  echo "expected $EXPECTED_COUNT encrypted YAML files, found ${#SECRET_FILES[@]}" >&2
  exit 1
}

CLEAN_HOME="$(mktemp -d)"
ERROR_LOG="$(mktemp)"
cleanup() {
  rm -rf "$CLEAN_HOME"
  rm -f "$ERROR_LOG"
}
trap cleanup EXIT
mkdir -p "$CLEAN_HOME/.config"

clean_env=(
  env -i
  "PATH=$PATH"
  "HOME=$CLEAN_HOME"
  "XDG_CONFIG_HOME=$CLEAN_HOME/.config"
)

# The clean environment must not discover the operator's normal age identity.
if "${clean_env[@]}" sops --decrypt "${SECRET_FILES[0]}" >/dev/null 2>"$ERROR_LOG"; then
  echo "clean environment decrypted without the recovered key" >&2
  exit 1
fi

success_count=0
for file in "${SECRET_FILES[@]}"; do
  : >"$ERROR_LOG"
  if ! "${clean_env[@]}" "SOPS_AGE_KEY_FILE=$KEY_FILE" sops --decrypt "$file" >/dev/null 2>"$ERROR_LOG"; then
    echo "decryption failed: ${file#"$ROOT"/}" >&2
    exit 1
  fi
  success_count=$((success_count + 1))
  printf 'ok %s\n' "${file#"$ROOT"/}"
done

printf 'PASS: recipient matched; clean environment rejected ambient access; decrypted %d/%d files\n' \
  "$success_count" "$EXPECTED_COUNT"
