#!/usr/bin/env bash
set -euo pipefail

NODE="daisy"
CTID="134"
HOST="dandelion-stage"

config_json="$(ssh -o BatchMode=yes -o ConnectTimeout=10 "root@$NODE" "pvesh get /nodes/$NODE/lxc/$CTID/config --output-format=json")"
jq -e --arg host "$HOST" '
  .hostname == $host
  and .cores == 2
  and .memory == 3072
  and .swap == 1024
  and (.unprivileged // 0) == 1
  and (.onboot // 0) == 0
  and (.protection // 0) == 1
  and (.rootfs | contains("local-zfs:"))
  and (.rootfs | contains("size=64G"))
' <<<"$config_json" >/dev/null

ssh -o BatchMode=yes -o ConnectTimeout=10 "$HOST" 'set -euo pipefail
  test "$(hostname -s)" = dandelion-stage
  test -f /etc/dandelion-stage/SAFETY
  grep -Fxq canonical_identity_forbidden=dandelion /etc/dandelion-stage/SAFETY
  grep -Fxq service_vip_forbidden=svc:gitea /etc/dandelion-stage/SAFETY
  systemctl is-active --quiet postgresql.service
  systemctl is-active --quiet gitea.service
  systemctl is-active --quiet tailscaled.service
  curl -fsS http://127.0.0.1:3000/api/v1/version >/dev/null
  grep -Eq "^ENABLED[[:space:]]*=[[:space:]]*false$" /var/lib/gitea/custom/conf/app.ini
  ! systemctl --failed --no-legend | grep -q .
  ! systemctl list-unit-files | grep -q tailscale-serve-gitea
  ! tailscale serve status --json 2>/dev/null | jq -e '\''.. | strings | select(. == "svc:gitea")'\'' >/dev/null
  self_json="$(tailscale status --self --json)"
  jq -e '\''.Self.HostName == "dandelion-stage" and ((.Self.DNSName | sub("\\.$"; "")) == "host.tailnet.example")'\'' <<<"$self_json" >/dev/null
'

printf 'Dandelion staging check OK: CT134 native Gitea/PostgreSQL, temporary identity, no production VIP\n'
