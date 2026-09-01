#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIRROR=/opt/daisy-apps/oss/mirror
MARKER="$MIRROR/.OSS_MUTAGEN_MIRROR"
UNIT=oss-live.service

"$ROOT/bootstrap-live.sh"

[[ -f "$MARKER" ]] || { echo "missing Mutagen mirror marker: $MARKER" >&2; exit 1; }
[[ "$(stat -c '%U:%G:%a' "$MARKER")" == root:oss:444 ]] || {
  echo "unsafe mirror marker ownership or mode" >&2
  exit 1
}
for file in package.json package-lock.json scripts/live-pocketbase.mjs scripts/aster-ops-bridge.mjs; do
  [[ -f "$MIRROR/$file" ]] || { echo "incomplete synchronized mirror: $file" >&2; exit 1; }
done
[[ -f /opt/daisy-apps/oss/.env ]] || { echo "missing runtime secret env" >&2; exit 1; }
[[ -d /opt/daisy-apps/oss/data/pb_data ]] || { echo "missing persistent PocketBase data" >&2; exit 1; }

if [[ ! -x /opt/daisy-apps/oss/runtime/bin/pocketbase ]]; then
  source_binary=/opt/daisy-apps/oss/app/.bin/pocketbase
  [[ -x "$source_binary" ]] || { echo "no validated PocketBase binary available for cutover" >&2; exit 1; }
  install -m 0755 -o root -g root "$source_binary" /opt/daisy-apps/oss/runtime/bin/pocketbase
fi
/opt/daisy-apps/oss/runtime/bin/pocketbase --version | grep -Fq '0.38.1'

install -m 0644 -o root -g root "$ROOT/oss-live.conf" /etc/oss-live/oss-live.conf
install -m 0644 -o root -g root "$ROOT/process-compose.yml" /etc/oss-live/process-compose.yml
install -m 0644 -o root -g root "$ROOT/oss-live.service" "/etc/systemd/system/$UNIT"
systemd-analyze verify "/etc/systemd/system/$UNIT"

runuser -u oss -- env \
  HOME=/opt/daisy-apps/oss/runtime/home \
  npm_config_cache=/opt/daisy-apps/oss/cache/npm \
  bash -c "cd '$MIRROR' && npm ci --no-audit --no-fund"
runuser -u oss -- env \
  HOME=/opt/daisy-apps/oss/runtime/home \
  PATH=/usr/local/bin:/usr/bin:/bin \
  bash -c "set -e; set -a; source /etc/oss-live/oss-live.conf; set +a; cd '$MIRROR'; process-compose --no-server --dry-run -f /etc/oss-live/process-compose.yml"

systemctl stop "$UNIT" oss.service oss-ops.service 2>/dev/null || true
systemctl disable oss.service oss-ops.service 2>/dev/null || true
chown -R oss:oss /opt/daisy-apps/oss/data
chmod 0750 /opt/daisy-apps/oss/data /opt/daisy-apps/oss/data/pb_data
systemctl daemon-reload
systemctl enable --now "$UNIT"

for _ in $(seq 1 120); do
  if systemctl is-active --quiet "$UNIT" \
    && curl --fail --silent --output /dev/null http://127.0.0.1:3010/ \
    && curl --fail --silent --output /dev/null http://127.0.0.1:3010/api/health \
    && curl --fail --silent --output /dev/null http://127.0.0.1:8788/health; then
    echo "OSS personal-live runtime converged"
    exit 0
  fi
  sleep 1
done

systemctl status "$UNIT" --no-pager >&2 || true
journalctl -u "$UNIT" -n 120 --no-pager >&2 || true
exit 1
