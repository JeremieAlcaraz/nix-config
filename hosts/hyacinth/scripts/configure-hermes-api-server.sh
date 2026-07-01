#!/usr/bin/env bash
set -euo pipefail

SOURCE_DIR="${HYACINTH_SOURCE_DIR:-~/code/agents/harness/hermes-runtime}"
ENV_PATH="${HERMES_ENV_PATH:-${SOURCE_DIR}/.env}"
HOST="${HYACINTH_API_SERVER_HOST:-127.0.0.1}"
PORT="${HYACINTH_API_SERVER_PORT:-8642}"

log() { printf '[hyacinth-api-server] %s\n' "$*"; }
fail() { printf '[hyacinth-api-server] ERROR: %s\n' "$*" >&2; exit 1; }

[[ -f "$ENV_PATH" ]] || fail "missing Hermes .env: $ENV_PATH"
command -v ruby >/dev/null || fail "ruby is required to patch .env safely"

resolve_key() {
  if [[ -n "${API_SERVER_KEY:-}" ]]; then
    printf '%s' "$API_SERVER_KEY"
    return 0
  fi
  local existing=""
  existing="$(grep -E '^API_SERVER_KEY=' "$ENV_PATH" 2>/dev/null | head -n1 | cut -d= -f2- || true)"
  if [[ ${#existing} -ge 32 && "$existing" != "changeme"* && "$existing" != "placeholder"* ]]; then
    printf '%s' "$existing"
    return 0
  fi
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex 32
    return 0
  fi
  python3 - <<'PY'
import secrets
print(secrets.token_hex(32))
PY
}

api_key="$(resolve_key | tr -d '\r\n')"
[[ ${#api_key} -ge 32 ]] || fail "API_SERVER_KEY generation failed"

log "enabling loopback Hermes API server for internal Plannotator callbacks"
ruby - "$ENV_PATH" "$api_key" "$HOST" "$PORT" <<'RUBY'
path, key, host, port = ARGV
updates = {
  "API_SERVER_ENABLED" => "true",
  "API_SERVER_HOST" => host,
  "API_SERVER_PORT" => port,
  "API_SERVER_KEY" => key,
}
lines = File.exist?(path) ? File.read(path).split("\n", -1) : []
lines.pop if lines.last == ""
seen = {}
out = []
lines.each do |line|
  if line =~ /\A([A-Za-z_][A-Za-z0-9_]*)=/ && updates.key?($1)
    name = $1
    out << "#{name}=#{updates[name]}"
    seen[name] = true
  else
    out << line
  end
end
updates.each do |name, value|
  out << "#{name}=#{value}" unless seen[name]
end
File.write(path, out.join("\n") + "\n")
File.chmod(0600, path) rescue nil
RUBY

log "OK"
