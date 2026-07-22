#!/usr/bin/env bash
# shellcheck disable=SC2029 # The Clover CTID is intentionally expanded before remote pct execution.
set -euo pipefail
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
SOURCE_DIR="${HYACINTH_SOURCE_DIR:-~/code/agents/harness/hermes-runtime}"
DECLARATION="${HYACINTH_CLOVER_DECLARATION:-hosts/hyacinth/services/hermes-gateway/hermes-clover-provider.json}"
CLOVER_CTID="${CLOVER_CTID:-115}"
CONFIG_PATH="${HERMES_CONFIG_PATH:-${SOURCE_DIR}/config.yaml}"
ENV_PATH="${HERMES_ENV_PATH:-${SOURCE_DIR}/.env}"

log() { printf '[hyacinth-clover] %s\n' "$*"; }
fail() { printf '[hyacinth-clover] ERROR: %s\n' "$*" >&2; exit 1; }

[[ -f "$DECLARATION" ]] || fail "missing declaration: $DECLARATION"
[[ -f "$CONFIG_PATH" ]] || fail "missing Hermes config: $CONFIG_PATH"
[[ -f "$ENV_PATH" ]] || fail "missing Hermes .env: $ENV_PATH"
command -v ruby >/dev/null || fail "ruby is required to patch YAML safely"

is_enabled="$(ruby -rjson -e 'cfg=JSON.parse(File.read(ARGV[0])); puts cfg.fetch("enabled", true) ? "1" : "0"' "$DECLARATION")"
if [[ "$is_enabled" != "1" ]]; then
  log "Clover provider declaration disabled; leaving Hermes runtime unchanged"
  exit 0
fi

resolve_clover_key() {
  if [[ -n "${CLOVER_API_KEY:-}" ]]; then
    printf '%s' "$CLOVER_API_KEY"
    return 0
  fi
  ssh "$PROXMOX_NODE" "pct exec ${CLOVER_CTID} -- python3 - <<'PY'
from pathlib import Path
import re, sys
text = Path('/etc/cliproxyapi/config.yaml').read_text()
match = re.search(r'cpa_[A-Za-z0-9]+', text)
if not match:
    sys.exit('CLOVER_API_KEY not found in /etc/cliproxyapi/config.yaml')
print(match.group(0))
PY"
}

log "resolving Clover API key from runtime state"
clover_key="$(resolve_clover_key | tr -d '\r\n')"
[[ "$clover_key" == cpa_* ]] || fail "resolved Clover API key has unexpected format"

log "updating Hermes .env key reference without printing secret"
ruby - "$ENV_PATH" "$clover_key" <<'RUBY'
path, key = ARGV
lines = File.exist?(path) ? File.read(path).split("\n", -1) : []
lines.pop if lines.last == ""
out = []
seen = false
lines.each do |line|
  if line.start_with?("CLOVER_API_KEY=")
    out << "CLOVER_API_KEY=#{key}"
    seen = true
  else
    out << line
  end
end
out << "CLOVER_API_KEY=#{key}" unless seen
File.write(path, out.join("\n") + "\n")
File.chmod(0600, path) rescue nil
RUBY

log "patching Hermes config.yaml from versioned Clover declaration"
ruby -ryaml -rjson - "$CONFIG_PATH" "$DECLARATION" <<'RUBY'
config_path, declaration_path = ARGV
cfg = YAML.load_file(config_path) || {}
decl = JSON.parse(File.read(declaration_path))
provider_key = decl.fetch("provider_key")
model = decl.fetch("default_model")
base_url = decl.fetch("base_url")
transport = decl.fetch("transport", "codex_responses")
key_env = decl.fetch("key_env")

cfg["providers"] = {} unless cfg["providers"].is_a?(Hash)
cfg["providers"][provider_key] = {
  "name" => decl.fetch("display_name", provider_key),
  "api" => base_url,
  "key_env" => key_env,
  "default_model" => model,
  "transport" => transport,
}

cfg["model"] = {} unless cfg["model"].is_a?(Hash)
if decl.fetch("set_as_primary", false)
  cfg["model"]["provider"] = provider_key
  cfg["model"]["default"] = model
  cfg["model"]["base_url"] = base_url
  cfg["model"]["api_mode"] = transport
end

if decl.fetch("set_as_fallback", false)
  fallback = {
    "provider" => provider_key,
    "model" => model,
    "base_url" => base_url,
  }
  existing = cfg["fallback_providers"]
  existing = [] unless existing.is_a?(Array)
  existing = existing.reject { |entry| entry.is_a?(Hash) && entry["provider"] == provider_key }
  cfg["fallback_providers"] = [fallback] + existing
end

rewrite_from = decl["rewrite_auxiliary_from"].to_s
if !rewrite_from.empty? && cfg["auxiliary"].is_a?(Hash)
  cfg["auxiliary"].each_value do |entry|
    next unless entry.is_a?(Hash)
    next unless entry["provider"].to_s == rewrite_from
    entry["provider"] = provider_key
    entry["model"] = model if entry["model"].to_s.empty?
    entry["base_url"] = "" if entry.key?("base_url")
    entry["api_key"] = "" if entry.key?("api_key")
  end
end

File.write(config_path, YAML.dump(cfg))
File.chmod(0600, config_path) rescue nil
RUBY

log "validating Clover endpoint from marigold"
code="$(curl -sS -o /tmp/hyacinth-clover-models.json -w '%{http_code}' --max-time 15 \
  -H "Authorization: Bearer ${clover_key}" \
  "$(ruby -rjson -e 'cfg=JSON.parse(File.read(ARGV[0])); print cfg.fetch("base_url").sub(%r{/+$}, "") + "/models"' "$DECLARATION")")"
[[ "$code" == "200" ]] || { cat /tmp/hyacinth-clover-models.json >&2 || true; fail "Clover /models returned HTTP $code"; }

log "OK"
