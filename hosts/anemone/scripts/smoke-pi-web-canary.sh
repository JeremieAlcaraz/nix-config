#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
HOST="${MIMIFIT_PI_WEB_HOST:-anemone}"
CONFIRM="MIMIFIT-PI-WEB-LIVE-SMOKE"

case "$MODE" in
  dry-run)
    cat <<EOF
DRY RUN: execute one authenticated Pi Web canary lifecycle on $HOST.
  - call mimifit_query through HTTP/UIMessageStream
  - create one temporary custom-exercise proposal
  - prove its catalogue record does not exist
  - reject it in a separate Web turn and replay rejection
  - never call confirmation or canonical workout/catalogue mutation routes
Confirmation required: $CONFIRM
No request, proposal, credential, service or data mutation was performed.
EOF
    exit 0
    ;;
  apply)
    [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "confirmation must be $CONFIRM" >&2; exit 2; }
    ;;
  *) echo "Usage: $0 [dry-run|apply] [confirmation]" >&2; exit 2 ;;
esac

tailscale ssh "root@$HOST" 'set -euo pipefail
service=mimifit-pi-web-canary.service
systemctl is-active --quiet "$service"
curl -fsS http://127.0.0.1:8093/health | jq -e '\''.runtime == "pi"'\'' >/dev/null
set -a
# shellcheck disable=SC1091
source /etc/pi-telegram-channel/mimifit.env
set +a
[[ -n "${MIMIFIT_POCKETBASE_IDENTITY:-}" && -n "${MIMIFIT_POCKETBASE_PASSWORD:-}" ]]
work="$(mktemp -d /run/mimifit-pi-web-canary/smoke.XXXXXX)"
proposal_id=""
token=""
proposal_url=""
cleanup() {
  if [[ -n "$proposal_id" && -n "$proposal_url" && -n "$token" ]]; then
    status="$(curl -fsS --max-time 15 -H "authorization: $token" "$proposal_url" 2>/dev/null | jq -r .proposal.status 2>/dev/null || true)"
    if [[ "$status" == proposed ]]; then
      curl -fsS --max-time 15 -X POST -H "authorization: $token" -H "content-type: application/json" \
        --data "$(jq -cn --arg id "canary_emergency_cleanup_$(date +%s)" '\''{request_id:$id,confirmation:"REJECT_WORKOUT_AI_PROPOSAL"}'\'')" \
        "$proposal_url/reject" >/dev/null 2>&1 || true
      echo "[smoke] emergency rejection attempted for pending temporary proposal" >&2
    fi
  fi
  rm -rf "$work"
}
trap cleanup EXIT
chmod 700 "$work"
echo "[smoke] authenticate owner"

auth="$(curl -fsS --max-time 15 http://127.0.0.1:8090/api/collections/users/auth-with-password \
  -H "content-type: application/json" \
  --data "$(jq -cn --arg identity "$MIMIFIT_POCKETBASE_IDENTITY" --arg password "$MIMIFIT_POCKETBASE_PASSWORD" '\''{identity:$identity,password:$password}'\'')")"
token="$(jq -er .token <<<"$auth")"
owner="$(jq -er .record.id <<<"$auth")"
unset auth MIMIFIT_POCKETBASE_IDENTITY MIMIFIT_POCKETBASE_PASSWORD
[[ "$token" =~ ^[A-Za-z0-9._-]{16,4096}$ && "$owner" =~ ^[A-Za-z0-9_-]+$ ]]

echo "[smoke] reject prior pending pi_canary proposals, if any"
pending_json="$(curl -fsS --get --max-time 15 http://127.0.0.1:8090/api/collections/workout_ai_proposals/records \
  -H "authorization: $token" --data-urlencode perPage=50 --data-urlencode "filter=status = \"proposed\"")"
while IFS= read -r pending_id; do
  [[ "$pending_id" =~ ^[A-Za-z0-9_-]{1,64}$ ]] || continue
  curl -fsS --max-time 15 -X POST -H "authorization: $token" -H "content-type: application/json" \
    --data "$(jq -cn --arg id "canary_prior_cleanup_$(date +%s)_$RANDOM" '\''{request_id:$id,confirmation:"REJECT_WORKOUT_AI_PROPOSAL"}'\'')" \
    "http://127.0.0.1:8090/api/mimifit/v1/assistant/proposals/$pending_id/reject" >/dev/null
  echo "[smoke] rejected one prior pending temporary proposal"
done < <(jq -r '\''.items[] | select(any(.operations[]?; ((.target_client_id? // "") | startswith("pi_canary_")))) | .id'\'' <<<"$pending_json")
unset pending_json

chat() {
  local text="$1" output="$2" request_id="$3"
  jq -cn --arg text "$text" '\''{
    resource:{scope:"mimifit",channel:"web",workoutClientIds:[],catalogClientIds:[],includeNotes:false},
    messages:[{id:"canary-user",role:"user",parts:[{type:"text",text:$text}]}]
  }'\'' >"$work/request.json"
  curl -fsS --max-time 180 -N http://127.0.0.1:8093/api/chat \
    -H "authorization: Bearer $token" \
    -H "content-type: application/json" \
    -H "x-request-id: $request_id" \
    --data-binary @"$work/request.json" >"$output"
  ! grep -Eq '\''server-only|MIMIFIT_POCKETBASE_PASSWORD|sk-[A-Za-z0-9_-]{20,}|cpa_[A-Za-z0-9_-]{8,}'\'' "$output"
}

suffix="$(date +%s)_$RANDOM"
query_out="$work/query.stream"
echo "[smoke] query through Pi"
chat "Appelle mimifit_query pour résumer mes séances récentes. N’invente aucune donnée." "$query_out" "canary_query_$suffix"
grep -q '\''mimifit_query'\'' "$query_out"

client_id="pi_canary_$suffix"
proposal_out="$work/proposal.stream"
proposal_input="$(jq -cn --arg client_id "$client_id" --arg name "Pi Canary $suffix" '\''{
  operations:[{
    type:"catalog_create",
    target_client_id:$client_id,
    definition:{
      client_id:$client_id,
      name:$name,
      force:"static",
      level:"beginner",
      mechanic:"isolation",
      equipment:"other",
      primary_muscles:["abdominals"],
      secondary_muscles:[],
      category:"strength",
      instructions:["Positionne-toi puis effectue le mouvement de façon contrôlée."]
    }
  }],
  diff:{
    summary:("Créer l’exercice temporaire " + $name),
    changes:[{path:("/exercise_catalog/" + $client_id),after:$name}]
  }
}'\'')"
echo "[smoke] create review-first temporary proposal"
chat "Appelle mimifit_propose exactement avec cet objet JSON, sans modifier ni ajouter aucun champ : $proposal_input. Ne confirme rien." "$proposal_out" "canary_propose_$suffix"
unset proposal_input
proposal_id="$(python3 - "$proposal_out" <<'PY'
import json, sys

def walk(value):
    if isinstance(value, dict):
        if value.get("status") == "proposed" and isinstance(value.get("id"), str):
            return value["id"]
        for nested in value.values():
            found = walk(nested)
            if found:
                return found
    elif isinstance(value, list):
        for nested in value:
            found = walk(nested)
            if found:
                return found
    return None

for line in open(sys.argv[1]):
    if not line.startswith("data: "):
        continue
    raw = line[6:].strip()
    if raw == "[DONE]":
        continue
    try:
        found = walk(json.loads(raw))
    except json.JSONDecodeError:
        continue
    if found:
        print(found)
        raise SystemExit(0)
PY
)"
if [[ -z "$proposal_id" ]]; then
  proposal_id="$(curl -fsS --get --max-time 15 http://127.0.0.1:8090/api/collections/workout_ai_proposals/records \
    -H "authorization: $token" --data-urlencode perPage=50 --data-urlencode "filter=status = \"proposed\"" \
    | jq -r --arg client_id "$client_id" '\''.items[] | select(any(.operations[]?; (.target_client_id? == $client_id))) | .id'\'' | head -1)"
fi
if [[ ! "$proposal_id" =~ ^[A-Za-z0-9_-]{1,64}$ ]]; then
  python3 - "$proposal_out" <<'PY' >&2
import json, re, sys
seen = []
for line in open(sys.argv[1]):
    if not line.startswith("data: "):
        continue
    try:
        value = json.loads(line[6:])
    except json.JSONDecodeError:
        continue
    if not isinstance(value, dict):
        continue
    event = {key: value.get(key) for key in ("type", "toolName", "state") if isinstance(value.get(key), str)}
    event["keys"] = sorted(value.keys())
    if isinstance(value.get("input"), dict):
        event["syntheticInput"] = value["input"]
    message = value.get("errorText")
    if isinstance(message, str):
        event["error"] = re.sub(r"[A-Za-z0-9._-]{40,}", "[REDACTED]", message)[:240]
    safe_result = {}
    def collect(node):
        if isinstance(node, dict):
            for key, nested in node.items():
                if key in {"status", "code", "reply", "id", "presentation", "reason"} and isinstance(nested, str):
                    safe_result.setdefault(key, re.sub(r"[A-Za-z0-9._-]{80,}", "[REDACTED]", nested)[:300])
                elif key == "fields" and isinstance(nested, list) and all(isinstance(field, str) for field in nested):
                    safe_result.setdefault(key, nested[:12])
                else:
                    collect(nested)
        elif isinstance(node, list):
            for nested in node:
                collect(nested)
    collect(value.get("output"))
    if safe_result:
        event["result"] = safe_result
    if event and event not in seen:
        seen.append(event)
for event in seen[-20:]:
    print("[smoke diagnostic] " + json.dumps(event, ensure_ascii=False))
PY
  echo "[smoke] no durable temporary proposal was created" >&2
  exit 1
fi
proposal_url="http://127.0.0.1:8090/api/mimifit/v1/assistant/proposals/$proposal_id"
proposal_json="$(curl -fsS --max-time 15 -H "authorization: $token" "$proposal_url")"
[[ "$(jq -r .proposal.status <<<"$proposal_json")" == proposed ]]
actual_client_id="$(jq -er '\''.proposal.operations[] | select(.type == "catalog_create") | .target_client_id'\'' <<<"$proposal_json")"
count="$(curl -fsS --get --max-time 15 http://127.0.0.1:8090/api/collections/exercise_catalog/records \
  -H "authorization: $token" \
  --data-urlencode perPage=1 \
  --data-urlencode "filter=client_id = \"$actual_client_id\"" | jq -er .totalItems)"
[[ "$count" == 0 ]]
echo "[smoke] zero canonical catalogue writes proved"

reject_out="$work/reject.stream"
echo "[smoke] reject in separate Web turn"
chat "Rejette exactement la proposition $proposal_id." "$reject_out" "canary_reject_$suffix"
status="$(curl -fsS --max-time 15 -H "authorization: $token" "$proposal_url" | jq -er .proposal.status)"
if [[ "$status" != rejected ]]; then
  curl -fsS --max-time 15 -X POST -H "authorization: $token" -H "content-type: application/json" \
    --data "$(jq -cn --arg id "canary_cleanup_$suffix" '\''{request_id:$id,confirmation:"REJECT_WORKOUT_AI_PROPOSAL"}'\'')" \
    "$proposal_url/reject" >/dev/null
  echo "Web rejection turn failed; proposal was safely rejected by cleanup" >&2
  exit 1
fi
replay_out="$work/replay.stream"
echo "[smoke] replay rejection"
chat "Rejette exactement la proposition $proposal_id à nouveau." "$replay_out" "canary_replay_$suffix"
[[ "$(curl -fsS --max-time 15 -H "authorization: $token" "$proposal_url" | jq -er .proposal.status)" == rejected ]]
[[ "$(curl -fsS --get --max-time 15 http://127.0.0.1:8090/api/collections/exercise_catalog/records -H "authorization: $token" --data-urlencode perPage=1 --data-urlencode "filter=client_id = \"$actual_client_id\"" | jq -er .totalItems)" == 0 ]]
unset token proposal_json
trap - EXIT
rm -rf "$work"
echo "Pi Web live smoke passed: query, proposal, zero canonical writes, separate-turn rejection and replay validated"
'
