#!/usr/bin/env bash
set -euo pipefail
systemctl is-active --quiet mimirelation.service || {
  systemctl status mimirelation.service --no-pager >&2 || true
  journalctl -u mimirelation.service -n 80 --no-pager >&2 || true
  exit 1
}
REPO=$(systemctl show mimirelation.service --property=WorkingDirectory --value)
case "$REPO" in
  /srv/mimirelation/repo|/srv/jasmine-pi-dev/repo|/srv/mimirelation-dev/repo|/srv/mimirelation-dev/mimirelation|/srv/mimirelation) ;;
  *) echo 'unsupported MimiRelation source directory' >&2; exit 1 ;;
esac
diagnose() { journalctl -u mimirelation.service -n 120 --no-pager >&2 || true; exit 1; }
credential=/etc/mimirelation/mimiremind.env
[[ -f "$credential" ]] || { echo "missing $credential" >&2; exit 1; }
[[ "$(stat -c '%U:%G:%a' "$credential")" == root:root:600 ]] || { echo "unsafe MimiRemind credential metadata" >&2; exit 1; }
grep -Fxq 'MIMIREMIND_URL=https://host.tailnet.example' "$credential" || {
  echo "MimiRelation is not using the stable svc:mimiremind endpoint" >&2
  exit 1
}
for port in 5173 8170 8181; do
  ss -ltnH "( sport = :$port )" | grep -Fq "127.0.0.1:$port" || diagnose
  ss -ltnH "( sport = :$port )" | awk '{print $4}' | grep -Eq "^(0\\.0\\.0\\.0|\\[::\\]):$port$" && { echo "port $port is exposed" >&2; exit 1; }
done
runuser -u mimirelation -- /opt/infra/mimirelation/node/bin/node "$REPO/scripts/check-vite-module-graph.mjs" \
  --base=http://127.0.0.1:5173 --host=host.tailnet.example --concurrency=4 --minimum=20 || diagnose
runuser -u mimirelation -- /opt/infra/mimirelation/node/bin/node "$REPO/scripts/check-vite-module-graph.mjs" \
  --base=https://host.tailnet.example --concurrency=16 --minimum=20 || diagnose
curl -fsS --max-time 10 -H 'Host: host.tailnet.example' http://127.0.0.1:5173/api/health | jq -e '.code == 200' >/dev/null || diagnose
curl -fsS --max-time 10 http://127.0.0.1:8181/health | jq -e '.ok == true' >/dev/null || diagnose
grep -Fq "'/reminder-api'" "$REPO/vite.config.ts" || diagnose
grep -Fq "http://127.0.0.1:8181" "$REPO/vite.config.ts" || diagnose
! grep -R -E 'calendula.*:8787|https?://mimiremind\.tailnet-example\.ts\.net' "$REPO/src" >/dev/null || {
  echo 'browser source must not call MimiRemind or Calendula directly' >&2
  exit 1
}
printf 'MimiRelation live runtime and MimiRemind relay check passed\n'
