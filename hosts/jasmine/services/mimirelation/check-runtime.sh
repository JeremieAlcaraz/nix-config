#!/usr/bin/env bash
set -euo pipefail
systemctl is-active --quiet mimirelation.service || {
  systemctl status mimirelation.service --no-pager >&2 || true
  journalctl -u mimirelation.service -n 80 --no-pager >&2 || true
  runuser -u mimirelation -- env HOME=/srv/mimirelation PATH=/opt/infra/mimirelation/node/bin:/opt/infra/mimirelation/bin:/usr/local/bin:/usr/bin:/bin MIMIRELATION_LIVE=1 MIMIRELATION_WEB_PORT=5173 MIMIRELATION_POCKETBASE_PORT=8170 MIMIRELATION_DATA_DIR=/var/lib/mimirelation/pb_data MIMIRELATION_RUNTIME_DIR=/var/lib/mimirelation/runtime POCKETBASE_BINARY=/opt/infra/mimirelation/bin/pocketbase POCKETBASE_STRICT_PORT=1 timeout 10 /opt/infra/mimirelation/bin/process-compose -f process-compose.mimirelation.yml up >&2 || true
  exit 1
}
diagnose() { journalctl -u mimirelation.service -n 120 --no-pager >&2 || true; exit 1; }
for port in 5173 8170; do
  ss -ltnH "( sport = :$port )" | grep -Fq "127.0.0.1:$port" || diagnose
  ss -ltnH "( sport = :$port )" | awk '{print $4}' | grep -Eq "^(0\\.0\\.0\\.0|\\[::\\]):$port$" && { echo "port $port is exposed" >&2; exit 1; }
done
curl -fsS --max-time 10 -H 'Host: host.tailnet.example' http://127.0.0.1:5173/ | grep -Fq '<div id="root">' || diagnose
curl -fsS --max-time 10 -H 'Host: host.tailnet.example' http://127.0.0.1:5173/api/health | jq -e '.code == 200' >/dev/null || diagnose
printf 'MimiRelation live runtime check passed\n'
