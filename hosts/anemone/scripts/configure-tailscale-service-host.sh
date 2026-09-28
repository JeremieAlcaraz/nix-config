#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
CONFIRM="ANEMONE-TAILSCALE-SERVICE-HOST"
HOST="${MIMIFIT_TAILSCALE_TARGET:-anemone}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICES_FILE="$ROOT/ops/tailscale/services.json"
SERVICE_DIR="$ROOT/hosts/anemone/services/tailscale-service-host"
REMOTE_ARCHIVE="/run/anemone-tailscale-service-host.tar.gz"

render_inventory() {
  jq -er '
    [.services[] | select(.host == "root@anemone") | {
      name,
      port,
      mode: (.mode // "http")
    }] as $services
    | (($services | map(.name) | sort) == ["mimifit-assistant", "mimifit-pocketbase", "mimifit-web"]) as $expected
    | if $expected then
        $services[] | [.name, (.port | tostring), .mode] | @tsv
      else
        error("Anemone service inventory must contain exactly the three declared MimiFit services")
      end
  ' "$SERVICES_FILE"
}

inventory="$(render_inventory)"
while IFS=$'\t' read -r service port mode; do
  [[ "$port" =~ ^[1-9][0-9]*$ && "$port" -le 65535 ]] || { echo "invalid port for $service" >&2; exit 1; }
  [[ "$mode" == http ]] || { echo "unsupported Anemone service mode for $service: $mode" >&2; exit 1; }
done <<<"$inventory"

case "$MODE" in
  dry-run)
    cat <<EOF
DRY RUN: install the persistent Anemone Tailscale service-host reconciler.
  host:       $HOST
  inventory:  ops/tailscale/services.json
  services:
$(sed 's/^/    - /; s/\t/: localhost port /; s/\t/ mode=/' <<<"$inventory")
  lifecycle:  boot and tailscaled restart through systemd PartOf/BindsTo
  safety:     preserve application PIDs and every unrelated Serve entry
No service, systemd, Tailscale, policy or application mutation was performed.
EOF
    exit 0
    ;;
  apply)
    [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "confirmation must be $CONFIRM" >&2; exit 2; }
    ;;
  *)
    echo "Usage: $0 [dry-run|apply] [confirmation]" >&2
    exit 2
    ;;
esac

for file in reconcile.sh anemone-tailscale-service-host.service; do
  [[ -f "$SERVICE_DIR/$file" ]] || { echo "missing declared file: $SERVICE_DIR/$file" >&2; exit 1; }
done
bash -n "$SERVICE_DIR/reconcile.sh"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
install -m 0755 "$SERVICE_DIR/reconcile.sh" "$tmp/anemone-tailscale-service-host-reconcile"
install -m 0644 "$SERVICE_DIR/anemone-tailscale-service-host.service" "$tmp/anemone-tailscale-service-host.service"
printf '%s\n' "$inventory" >"$tmp/services.tsv"
chmod 0644 "$tmp/services.tsv"

# shellcheck disable=SC2016
before="$(tailscale ssh "root@$HOST" 'set -euo pipefail
jq -nc \
  --arg pocketbase "$(systemctl show -p MainPID --value mimifit-pocketbase.service)" \
  --arg piweb "$(systemctl show -p MainPID --value mimifit-pi-web.service)" \
  --arg caddy "$(systemctl show -p MainPID --value caddy.service)" \
  --arg telegram "$(systemctl show -p MainPID --value pi-telegram-channel.service)" \
  --argjson unrelated "$(tailscale serve get-config --all | jq -c '\''del(.services["svc:mimifit-pocketbase"], .services["svc:mimifit-assistant"], .services["svc:mimifit-web"])'\'')" \
  '\''{pocketbase:$pocketbase,piweb:$piweb,caddy:$caddy,telegram:$telegram,unrelated:$unrelated}'\''
')"
for field in pocketbase piweb caddy telegram; do
  [[ "$(jq -r ".$field" <<<"$before")" =~ ^[1-9][0-9]*$ ]] || { echo "invalid $field PID boundary" >&2; exit 1; }
done

tar --no-xattrs -C "$tmp" -czf - . \
  | tailscale ssh "root@$HOST" "umask 077; cat > '$REMOTE_ARCHIVE'"

tailscale ssh "root@$HOST" "REMOTE_ARCHIVE=$(printf '%q' "$REMOTE_ARCHIVE") bash -s" <<'REMOTE'
set -euo pipefail
work="$(mktemp -d)"
trap 'rm -rf "$work" "$REMOTE_ARCHIVE"' EXIT
tar -xzf "$REMOTE_ARCHIVE" -C "$work"
install -d -o root -g root -m 0755 /usr/local/libexec
install -d -o root -g root -m 0755 /etc/anemone-tailscale-service-host
install -m 0755 "$work/anemone-tailscale-service-host-reconcile" /usr/local/libexec/anemone-tailscale-service-host-reconcile
install -m 0644 "$work/services.tsv" /etc/anemone-tailscale-service-host/services.tsv
install -m 0644 "$work/anemone-tailscale-service-host.service" /etc/systemd/system/anemone-tailscale-service-host.service
systemd-analyze verify /etc/systemd/system/anemone-tailscale-service-host.service
systemctl daemon-reload
systemctl enable anemone-tailscale-service-host.service
# Restart explicitly so a failed/retrying previous revision cannot keep its old
# executable in memory after an idempotent redeploy.
systemctl restart anemone-tailscale-service-host.service
systemctl is-enabled --quiet anemone-tailscale-service-host.service
systemctl is-active --quiet anemone-tailscale-service-host.service
REMOTE

expected="POCKETBASE_PID=$(printf '%q' "$(jq -r .pocketbase <<<"$before")") PIWEB_PID=$(printf '%q' "$(jq -r .piweb <<<"$before")") CADDY_PID=$(printf '%q' "$(jq -r .caddy <<<"$before")") TELEGRAM_PID=$(printf '%q' "$(jq -r .telegram <<<"$before")") UNRELATED=$(printf '%q' "$(jq -c .unrelated <<<"$before")")"
tailscale ssh "root@$HOST" "$expected bash -s" <<'REMOTE'
set -euo pipefail
systemctl is-active --quiet tailscaled.service anemone-tailscale-service-host.service mimifit-pocketbase.service mimifit-pi-web.service caddy.service pi-telegram-channel.service
[[ "$(systemctl show -p MainPID --value mimifit-pocketbase.service)" == "$POCKETBASE_PID" ]]
[[ "$(systemctl show -p MainPID --value mimifit-pi-web.service)" == "$PIWEB_PID" ]]
[[ "$(systemctl show -p MainPID --value caddy.service)" == "$CADDY_PID" ]]
[[ "$(systemctl show -p MainPID --value pi-telegram-channel.service)" == "$TELEGRAM_PID" ]]
current="$(tailscale serve get-config --all)"
[[ "$(jq -c 'del(.services["svc:mimifit-pocketbase"], .services["svc:mimifit-assistant"], .services["svc:mimifit-web"])' <<<"$current")" == "$UNRELATED" ]]
while IFS=$'\t' read -r service port mode; do
  jq -e --arg service "svc:$service" --arg endpoint "http://127.0.0.1:$port" \
    '.services[$service].endpoints["tcp:443"] == $endpoint and .services[$service].advertised != false' \
    <<<"$current" >/dev/null
done </etc/anemone-tailscale-service-host/services.tsv
echo "Persistent Anemone Tailscale service-host reconciliation is enabled and healthy."
REMOTE
