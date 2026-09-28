#!/usr/bin/env bash
set -euo pipefail

CONFIG_FILE="${ANEMONE_TAILSCALE_SERVICES_FILE:-/etc/anemone-tailscale-service-host/services.tsv}"
TAILSCALE_BIN="${TAILSCALE_BIN:-tailscale}"
CURL_BIN="${CURL_BIN:-curl}"
JQ_BIN="${JQ_BIN:-jq}"
MAX_ATTEMPTS="${ANEMONE_TAILSCALE_MAX_ATTEMPTS:-60}"
RETRY_SECONDS="${ANEMONE_TAILSCALE_RETRY_SECONDS:-2}"

fail() {
  echo "anemone tailscale service reconciliation failed: $*" >&2
  exit 1
}

[[ -r "$CONFIG_FILE" ]] || fail "missing service inventory: $CONFIG_FILE"
[[ "$MAX_ATTEMPTS" =~ ^[1-9][0-9]*$ ]] || fail "invalid attempt count: $MAX_ATTEMPTS"
[[ "$RETRY_SECONDS" =~ ^[0-9]+([.][0-9]+)?$ ]] || fail "invalid retry delay: $RETRY_SECONDS"

mapfile -t services < <(grep -Ev '^[[:space:]]*(#|$)' "$CONFIG_FILE")
[[ "${#services[@]}" -gt 0 ]] || fail "service inventory is empty"

online=0
for _ in $(seq 1 "$MAX_ATTEMPTS"); do
  if "$TAILSCALE_BIN" status --json 2>/dev/null \
    | "$JQ_BIN" -e '.BackendState == "Running" and .Self.Online == true' >/dev/null; then
    online=1
    break
  fi
  sleep "$RETRY_SECONDS"
done
[[ "$online" == 1 ]] || fail "tailscaled did not become online"

for row in "${services[@]}"; do
  IFS=$'\t' read -r service port mode extra <<<"$row"
  [[ -n "$service" && "$service" =~ ^[a-z0-9][a-z0-9-]*$ ]] || fail "invalid service name"
  [[ "$port" =~ ^[1-9][0-9]*$ && "$port" -le 65535 ]] || fail "invalid port for $service"
  [[ -z "${extra:-}" ]] || fail "unexpected inventory fields for $service"
  [[ "$mode" == http ]] || fail "unsupported mode for $service: $mode"

  backend_ready=0
  for _ in $(seq 1 "$MAX_ATTEMPTS"); do
    if "$CURL_BIN" -sS -o /dev/null --max-time 5 "http://127.0.0.1:$port/"; then
      backend_ready=1
      break
    fi
    sleep "$RETRY_SECONDS"
  done
  [[ "$backend_ready" == 1 ]] || fail "backend unavailable for svc:$service on 127.0.0.1:$port"

  # The endpoint mapping persists across tailscaled restarts, but an explicit
  # false advertisement does not self-heal. Re-advertise the named service,
  # then reassert only its canonical endpoint mapping.
  "$TAILSCALE_BIN" serve advertise "svc:$service"
  "$TAILSCALE_BIN" serve --yes --bg --service="svc:$service" --https=443 \
    "http://127.0.0.1:$port"
done

config="$($TAILSCALE_BIN serve get-config --all)"
for row in "${services[@]}"; do
  IFS=$'\t' read -r service port mode extra <<<"$row"
  # shellcheck disable=SC2016
  "$JQ_BIN" -e \
    --arg service "svc:$service" \
    --arg endpoint "http://127.0.0.1:$port" \
    '.services[$service].endpoints["tcp:443"] == $endpoint and .services[$service].advertised != false' \
    <<<"$config" >/dev/null
done

echo "Anemone Tailscale service host reconciled ${#services[@]} advertised service(s)."
