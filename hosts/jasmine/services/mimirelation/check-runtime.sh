#!/usr/bin/env bash
set -euo pipefail
systemctl is-active --quiet mimirelation.service
for port in 5173 8170; do
  ss -ltnH "( sport = :$port )" | grep -Fq "127.0.0.1:$port"
  ss -ltnH "( sport = :$port )" | grep -Eq '(^| )((0\.0\.0\.0)|\[::\]):' && { echo "port $port is exposed" >&2; exit 1; }
done
curl -fsS --max-time 10 -H 'Host: host.tailnet.example' http://127.0.0.1:5173/ | grep -Fq '<div id="root">'
curl -fsS --max-time 10 -H 'Host: host.tailnet.example' http://127.0.0.1:5173/api/health | jq -e '.code == 200' >/dev/null
printf 'MimiRelation live runtime check passed\n'
