#!/usr/bin/env bash
set -euo pipefail

[[ "${MIMIFIT_ASSISTANT_MODE:-}" == "openai" ]] || {
  echo "mimifit-assistant production mode must be openai" >&2
  exit 1
}
[[ "${MIMIFIT_ASSISTANT_PORT:-}" == "8091" ]] || {
  echo "mimifit-assistant production port must be 8091" >&2
  exit 1
}
[[ "${MIMIFIT_POCKETBASE_URL:-}" == "http://127.0.0.1:8090" ]] || {
  echo "mimifit-assistant PocketBase URL must remain loopback-only" >&2
  exit 1
}
[[ "${OPENAI_MODEL:-}" =~ ^[A-Za-z0-9._:-]{1,128}$ ]] || {
  echo "mimifit-assistant model identifier is invalid" >&2
  exit 1
}
key="${OPENAI_API_KEY:-}"
[[ "$key" =~ ^sk-[A-Za-z0-9_-]+$ && ${#key} -ge 23 && ${#key} -le 515 ]] || {
  echo "mimifit-assistant provider credential is missing or invalid" >&2
  exit 1
}
unset key
