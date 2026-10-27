#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
CLOVER_CTID="${CLOVER_CTID:-115}"
PROXMOX_NODE="${PROXMOX_NODE:-crocus}"
BUTTERCUP_HOST="${BUTTERCUP_TAILSCALE_TARGET:-root@buttercup}"
CLOVER_URL="${CLOVER_URL:-https://host.tailnet.example/v1}"
DEFAULT_MODEL="${MIMIBOOK_CLOVER_DEFAULT_MODEL:-gpt-5.6-luna}"
CONFIRM="MIMIBOOK-CLOVER-BUTTERCUP"

fail() { printf '[mimibook-clover] ERROR: %s\n' "$*" >&2; exit 1; }
case "$MODE" in
  dry-run)
    cat <<EOF
Mimibook Clover provider plan
  source: CT $CLOVER_CTID on $PROXMOX_NODE
  endpoint: $CLOVER_URL
  target: $BUTTERCUP_HOST
  Pi state: /var/lib/mimibook/pi-agent/models.json
  credential: /etc/mimibook/clover-api-key (root:mimibook 0640)
  default: clover/$DEFAULT_MODEL
All models advertised by Clover will be configured; no secret is read or transferred in dry-run.
EOF
    exit 0 ;;
  apply) [[ "$CONFIRMATION" == "$CONFIRM" ]] || fail "confirmation must be $CONFIRM" ;;
  *) fail "Usage: $0 [dry-run|apply] [confirmation]" ;;
esac

key="$(ssh "$PROXMOX_NODE" "pct exec '$CLOVER_CTID' -- python3 -c 'import re; from pathlib import Path; m=re.search(r\"cpa_[A-Za-z0-9_-]+\", Path(\"/etc/cliproxyapi/config.yaml\").read_text()); assert m; print(m.group(0))'")"
key="$(printf %s "$key" | tr -d '\r\n')"
[[ "$key" == cpa_* ]] || fail "Clover credential has an unexpected shape"

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT; chmod 700 "$tmp"
printf %s "$key" > "$tmp/clover-api-key"; chmod 600 "$tmp/clover-api-key"
printf 'header = "Authorization: Bearer %s"\n' "$key" | curl -fsS --config - --max-time 30 "$CLOVER_URL/models" > "$tmp/models.json"
unset key
jq -e --arg default "$DEFAULT_MODEL" '.data | ((type == "array") and (map(.id) | index($default) != null))' "$tmp/models.json" >/dev/null || fail "Clover does not advertise $DEFAULT_MODEL"
jq -e '.data | map(select(.id | type == "string")) | length > 0' "$tmp/models.json" >/dev/null || fail "Clover advertised no usable models"
chmod 600 "$tmp/models.json"

tar -C "$tmp" -czf - clover-api-key models.json | tailscale ssh "$BUTTERCUP_HOST" 'set -euo pipefail; tmp=$(mktemp -d); trap '\''rm -rf "$tmp"'\'' EXIT; tar -xzf - -C "$tmp"; install -d -o root -g mimibook-workspaces -m 0750 /etc/mimibook; install -m 0640 -o root -g mimibook "$tmp/clover-api-key" /etc/mimibook/clover-api-key; install -d -o mimibook -g mimibook -m 0700 /var/lib/mimibook/pi-agent; MODELS="$tmp/models.json" python3 - <<'"'"'PY'"'"'
import json, os
from pathlib import Path
agent = Path("/var/lib/mimibook/pi-agent")
models_path = agent / "models.json"
models = json.loads(models_path.read_text()) if models_path.exists() else {"providers": {}}
ids = sorted({item["id"] for item in json.loads(Path(os.environ["MODELS"]).read_text())["data"] if isinstance(item, dict) and isinstance(item.get("id"), str)})
models.setdefault("providers", {})["clover"] = {
  "baseUrl": "https://host.tailnet.example/v1",
  "api": "openai-responses",
  "apiKey": "!cat /etc/mimibook/clover-api-key",
  "models": [{"id": model, "name": model + " via Clover", "reasoning": True, "input": ["text"], "contextWindow": 272000, "maxTokens": 128000} for model in ids],
}
models_path.write_text(json.dumps(models, indent=2) + "\n")
settings_path = agent / "settings.json"
settings = json.loads(settings_path.read_text()) if settings_path.exists() else {}
enabled = [value for value in settings.get("enabledModels", []) if not (isinstance(value, str) and value.startswith("clover/"))]
enabled[:0] = ["clover/" + model for model in ids]
settings["enabledModels"] = enabled
settings["defaultProvider"] = "clover"
settings["defaultModel"] = "gpt-5.6-luna"
settings_path.write_text(json.dumps(settings, indent=2) + "\n")
os.chmod(models_path, 0o600); os.chmod(settings_path, 0o600)
PY
chown mimibook:mimibook /var/lib/mimibook/pi-agent/{models.json,settings.json}'

tailscale ssh "$BUTTERCUP_HOST" 'set -euo pipefail; key=$(cat /etc/mimibook/clover-api-key); trap '\''unset key'\'' EXIT; models=$(printf '\''header = "Authorization: Bearer %s"\n'\'' "$key" | curl -fsS --config - --max-time 30 https://host.tailnet.example/v1/models); jq -er '\''.data[] | .id | select(type == "string")'\'' <<<"$models" | sort -u; payload=$(jq -nc '\''{model:"gpt-5.6-luna",input:"Reply only OK.",max_output_tokens:16}'\''); response=$(printf '\''header = "Authorization: Bearer %s"\nheader = "Content-Type: application/json"\n'\'' "$key" | curl -fsS --config - --max-time 60 -d "$payload" https://host.tailnet.example/v1/responses); jq -e '\''.status == "completed" and .error == null'\'' <<<"$response" >/dev/null'
printf '[mimibook-clover] configured and verified Clover catalog; Luna is default\n'
