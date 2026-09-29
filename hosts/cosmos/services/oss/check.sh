#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-full}"
case "$MODE" in local|full) ;; *) echo "Usage: check.sh [local|full]" >&2; exit 2 ;; esac

MIRROR=/opt/daisy-apps/oss/mirror
MARKER="$MIRROR/.OSS_MUTAGEN_MIRROR"

[[ "$(hostname -s)" == cosmos ]] || { echo "unexpected hostname: $(hostname -s)" >&2; exit 1; }
[[ -r "$MARKER" ]] || { echo "missing mirror marker" >&2; exit 1; }
[[ "$(stat -c '%U:%G:%a' "$MARKER")" == root:oss:444 ]] || { echo "unsafe mirror marker" >&2; exit 1; }
[[ -d /opt/daisy-apps/oss/data/pb_data ]] || { echo "missing PocketBase data" >&2; exit 1; }
[[ "$(stat -c '%U:%G:%a' /opt/daisy-apps/oss/data/pb_data)" == oss:oss:750 ]] || { echo "unsafe PocketBase data ownership or mode" >&2; exit 1; }
[[ "$MIRROR" != /opt/daisy-apps/oss/data* ]] || { echo "data overlaps mirror" >&2; exit 1; }
[[ -x /opt/daisy-apps/oss/ops/infra/hosts/aster/scripts/pi-task-run.sh ]] || { echo "missing Aster ops task contract" >&2; exit 1; }

systemctl is-enabled --quiet oss-live.service
systemctl is-active --quiet oss-live.service
[[ "$(systemctl show oss-live.service -p User --value)" == oss ]]
if systemctl is-active --quiet oss.service || systemctl is-active --quiet oss-ops.service; then
  echo "legacy immutable runtime units remain active" >&2
  exit 1
fi

curl --fail --silent --show-error --output /dev/null http://127.0.0.1:3010/
curl --fail --silent --show-error --output /dev/null http://127.0.0.1:3010/api/health
curl --fail --silent --show-error --output /dev/null http://127.0.0.1:8788/health
curl --fail --silent --show-error http://127.0.0.1:8788/aster/status | jq -e '.ok == true' >/dev/null
curl --fail --silent --show-error http://127.0.0.1:8788/aster/models | jq -e '.ok == true and (.models | length > 0)' >/dev/null

listeners="$(ss -H -ltn)"
for port in 3010 8090 8788; do
  grep -Fq "127.0.0.1:$port" <<<"$listeners" || { echo "port $port is not loopback-only" >&2; exit 1; }
done
if grep -Eq '(^|[[:space:]])(0\.0\.0\.0|\*):(3010|8090|8788)([[:space:]]|$)' <<<"$listeners"; then
  echo "OSS listener exposed outside loopback" >&2
  exit 1
fi
for process in process-compose vite live-pocketbase.mjs aster-ops-bridge.mjs; do
  pgrep -u oss -f "$process" >/dev/null || { echo "missing runtime process: $process" >&2; exit 1; }
done

if [[ "$MODE" == full ]]; then
  curl --fail --silent --show-error --output /dev/null https://host.tailnet.example/
  curl --fail --silent --show-error --output /dev/null https://host.tailnet.example/api/health
  curl --fail --silent --show-error --output /dev/null https://host.tailnet.example/health
fi

printf 'OSS personal-live check OK (%s)\n' "$MODE"
