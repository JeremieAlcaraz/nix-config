#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
HOST_DIR="${ROOT_DIR}/hosts/camellia"
SERVICE_DIR="${HOST_DIR}/services/j12z-admin"
SECRETS_FILE="${CAMELLIA_SECRETS_FILE:-${ROOT_DIR}/hosts/camellia/secrets/camellia.yaml}"
COMMON_SECRETS_FILE="${CAMELLIA_COMMON_SECRETS_FILE:-${ROOT_DIR}/secrets/common.yaml}"
TS_IP="${CAMELLIA_TS_IP:-192.0.2.20}"
SSH_TARGET="root@${TS_IP}"
DOMAIN="${CAMELLIA_DOMAIN:-admin.jeremiealcaraz.com}"
CF_ZONE="${CAMELLIA_CF_ZONE:-jeremiealcaraz.com}"
CF_RECORD="${CAMELLIA_CF_RECORD:-admin}"
CADDY_VERSION="${CAMELLIA_CADDY_VERSION:-v2.11.3}"
XCADDY_VERSION="${CAMELLIA_XCADDY_VERSION:-v0.4.6}"

log() { printf '[camellia-apply] %s\n' "$*"; }
need() { command -v "$1" >/dev/null 2>&1 || { echo "missing required command: $1" >&2; exit 127; }; }

need tailscale
need sops
need jq
need curl

"${HOST_DIR}/scripts/provision.sh"

log "checking Tailscale SSH to ${TS_IP}"
tailscale ssh "$SSH_TARGET" 'hostname; whoami; systemctl is-active tailscaled' >/dev/null

log "bootstrapping runtime packages, directories and Caddy service"
tailscale ssh "$SSH_TARGET" "bash -s" <<REMOTE
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update >/dev/null
apt-get install -y ca-certificates curl tar systemd caddy git golang-go >/dev/null
mkdir -p /srv/j12z-admin/releases/bootstrap /etc/j12z-admin /etc/caddy /usr/local/bin /var/lib/j12z-admin
if [ ! -f /srv/j12z-admin/releases/bootstrap/index.html ]; then
  printf '%s\n' '<!doctype html><html><body><h1>camellia admin bootstrap</h1></body></html>' > /srv/j12z-admin/releases/bootstrap/index.html
fi
if [ ! -e /srv/j12z-admin/current ]; then
  ln -sfn /srv/j12z-admin/releases/bootstrap /srv/j12z-admin/current
fi
if [ ! -x /usr/local/bin/caddy-custom ] || ! /usr/local/bin/caddy-custom version | grep -q '${CADDY_VERSION#v}'; then
  GOBIN=/usr/local/bin go install github.com/caddyserver/xcaddy/cmd/xcaddy@'${XCADDY_VERSION}'
  tmp=\$(mktemp -d)
  (cd "\$tmp" && /usr/local/bin/xcaddy build '${CADDY_VERSION}' --with github.com/caddy-dns/cloudflare >/dev/null)
  install -m 0755 "\$tmp/caddy" /usr/local/bin/caddy-custom
  rm -rf "\$tmp"
fi
mkdir -p /etc/systemd/system/caddy.service.d
cat >/etc/systemd/system/caddy.service.d/override.conf <<'EOF'
[Service]
EnvironmentFile=/etc/j12z-admin/cloudflare.env
ExecStart=
ExecStart=/usr/local/bin/caddy-custom run --config /etc/caddy/Caddyfile
ExecReload=
ExecReload=/usr/local/bin/caddy-custom reload --config /etc/caddy/Caddyfile --force
EOF
systemctl daemon-reload
systemctl enable caddy >/dev/null
REMOTE

log "deploying encrypted secrets to /etc/j12z-admin"
[ -f "$SECRETS_FILE" ] || { echo "missing secrets file: $SECRETS_FILE" >&2; exit 1; }
[ -f "$COMMON_SECRETS_FILE" ] || { echo "missing common secrets file: $COMMON_SECRETS_FILE" >&2; exit 1; }
cloudflare_token="$(sops -d --extract '["cloudflare"]["jeremiealcaraz_dns_api_token"]' "$COMMON_SECRETS_FILE")"
[ -n "$cloudflare_token" ] || { echo "missing shared Cloudflare DNS API token" >&2; exit 1; }
printf 'CLOUDFLARE_API_TOKEN=%s\n' "$cloudflare_token" \
  | tailscale ssh "$SSH_TARGET" "umask 077; cat >/etc/j12z-admin/cloudflare.env"
unset cloudflare_token
sops -d --extract '["camellia"]["cert_alert_env"]' "$SECRETS_FILE" \
  | tailscale ssh "$SSH_TARGET" "umask 077; cat >/etc/j12z-admin/cert-alert.env"

tmpdir="$(mktemp -d)"
trap 'rm -rf "$tmpdir"' EXIT
cp "${SERVICE_DIR}/Caddyfile" "$tmpdir/Caddyfile"
cp "${SERVICE_DIR}/cert-alert/admin-cert-expiry-check.sh" "$tmpdir/admin-cert-expiry-check.sh"
cp "${SERVICE_DIR}/systemd/admin-cert-expiry-check.service" "$tmpdir/admin-cert-expiry-check.service"
cp "${SERVICE_DIR}/systemd/admin-cert-expiry-check.timer" "$tmpdir/admin-cert-expiry-check.timer"
cp "${SERVICE_DIR}/systemd/caddy-recovery.conf" "$tmpdir/caddy-recovery.conf"

log "deploying Caddyfile and cert alert units"
tar -C "$tmpdir" -czf - . | tailscale ssh "$SSH_TARGET" '
set -euo pipefail
tmp=$(mktemp -d)
tar -xzf - -C "$tmp"
backup="/etc/caddy/Caddyfile.bak.$(date -u +%Y%m%dT%H%M%SZ)"
[ -f /etc/caddy/Caddyfile ] && cp /etc/caddy/Caddyfile "$backup" || true
install -m 0644 "$tmp/Caddyfile" /etc/caddy/Caddyfile
install -m 0755 "$tmp/admin-cert-expiry-check.sh" /usr/local/bin/admin-cert-expiry-check.sh
install -m 0644 "$tmp/admin-cert-expiry-check.service" /etc/systemd/system/admin-cert-expiry-check.service
install -m 0644 "$tmp/admin-cert-expiry-check.timer" /etc/systemd/system/admin-cert-expiry-check.timer
install -m 0644 "$tmp/caddy-recovery.conf" /etc/systemd/system/caddy.service.d/recovery.conf
rm -rf "$tmp"
set -a
. /etc/j12z-admin/cloudflare.env
set +a
/usr/local/bin/caddy-custom validate --config /etc/caddy/Caddyfile
systemctl daemon-reload
systemctl enable --now admin-cert-expiry-check.timer >/dev/null
systemctl restart caddy
'

log "syncing Cloudflare DNS ${DOMAIN} -> ${TS_IP}"
CLOUDFLARE_API_TOKEN="$(sops -d --extract '["cloudflare"]["jeremiealcaraz_dns_api_token"]' "$COMMON_SECRETS_FILE")"
: "${CLOUDFLARE_API_TOKEN:?missing shared CLOUDFLARE_API_TOKEN}"
zone_id="$(curl -fsS -H "Authorization: Bearer ${CLOUDFLARE_API_TOKEN}" -H 'Content-Type: application/json' "https://api.cloudflare.com/client/v4/zones?name=${CF_ZONE}" | jq -r '.result[0].id // empty')"
[ -n "$zone_id" ] || { echo "Cloudflare zone not found: ${CF_ZONE}" >&2; exit 1; }
record_name="${CF_RECORD}.${CF_ZONE}"
record_json="$(curl -fsS -H "Authorization: Bearer ${CLOUDFLARE_API_TOKEN}" -H 'Content-Type: application/json' "https://api.cloudflare.com/client/v4/zones/${zone_id}/dns_records?type=A&name=${record_name}")"
record_id="$(printf '%s' "$record_json" | jq -r '.result[0].id // empty')"
payload="$(jq -cn --arg type A --arg name "$record_name" --arg content "$TS_IP" '{type:$type,name:$name,content:$content,ttl:1,proxied:false}')"
if [ -n "$record_id" ]; then
  curl -fsS -X PATCH -H "Authorization: Bearer ${CLOUDFLARE_API_TOKEN}" -H 'Content-Type: application/json' --data "$payload" "https://api.cloudflare.com/client/v4/zones/${zone_id}/dns_records/${record_id}" >/dev/null
else
  curl -fsS -X POST -H "Authorization: Bearer ${CLOUDFLARE_API_TOKEN}" -H 'Content-Type: application/json' --data "$payload" "https://api.cloudflare.com/client/v4/zones/${zone_id}/dns_records" >/dev/null
fi
unset CLOUDFLARE_API_TOKEN

log "running smoke checks"
"${HOST_DIR}/scripts/check.sh"
