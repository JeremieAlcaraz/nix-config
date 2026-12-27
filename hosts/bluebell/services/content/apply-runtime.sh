#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONTENT_ROOT=/srv/mimicontent/content
UNIT=content.service

for file in content.conf content.service content-live-dev.conf content-live-dev.service workspace/prepare-runtime.sh; do
  [[ -f "$ROOT/$file" ]] || { echo "missing runtime declaration: $file" >&2; exit 1; }
done
[[ -d /srv/mimicontent/.git && -d "$CONTENT_ROOT" && -f /srv/mimicontent-dev/.infra-workspace.json ]] || {
  echo "missing MimiContent workspace; run just workspace plan bluebell mimicontent" >&2
  exit 1
}

[[ -x /opt/mimicontent/releases/current/kiwifs ]] || {
  echo "no compiled MimiContent release; run release/manage.py deliver, then point releases/current at it" >&2
  exit 1
}

install -d -m 0755 -o contentdev -g contentdev \
  /var/cache/content/go-build \
  /var/cache/content/go-mod \
  /var/cache/content/npm \
  /var/cache/content/xdg \
  /var/lib/content/go \
  /var/lib/content/runtime \
  /var/lib/content/runtime/kiwi-state \
  /var/lib/content/runtime-dev \
  /var/lib/content/runtime-dev/kiwi-state
bash "$ROOT/workspace/prepare-runtime.sh"
systemctl stop "$UNIT" 2>/dev/null || true
install -m 0644 -o contentdev -g contentdev /dev/null /var/lib/content/runtime/server.lock
install -m 0644 -o contentdev -g contentdev /dev/null /var/lib/content/runtime-dev/server.lock
install -m 0644 -o root -g root "$ROOT/content.conf" /etc/content/content.conf
install -m 0644 -o root -g root "$ROOT/content.service" "/etc/systemd/system/$UNIT"
# Développement à la demande : installé, jamais activé au démarrage.
install -m 0644 -o root -g root "$ROOT/content-live-dev.conf" /etc/content/content-live-dev.conf
install -m 0644 -o root -g root "$ROOT/content-live-dev.service" /etc/systemd/system/content-live-dev.service

systemd-analyze verify "/etc/systemd/system/$UNIT" /etc/systemd/system/content-live-dev.service

run_as_contentdev() {
  runuser -u contentdev -- env \
    HOME=/srv/j12zcontent \
    PATH=/usr/local/bin:/usr/bin:/bin \
    GOCACHE=/var/cache/content/go-build \
    GOMODCACHE=/var/cache/content/go-mod \
    GOPATH=/var/lib/content/go \
    npm_config_cache=/var/cache/content/npm \
    XDG_CACHE_HOME=/var/cache/content/xdg \
    "$@"
}

run_as_contentdev bash -c \
  "set -a; source /etc/content/content-live-dev.conf; set +a; cd /srv/mimicontent/apps/kiwifs; process-compose --no-server --dry-run -f process-compose.j12z.yaml"

systemctl daemon-reload
systemctl enable --now "$UNIT"

for _ in $(seq 1 180); do
  if systemctl is-active --quiet "$UNIT" \
    && curl --fail --silent --show-error --output /dev/null http://127.0.0.1:5174/health; then
    echo "content runtime converged"
    exit 0
  fi
  sleep 1
done

systemctl status "$UNIT" --no-pager >&2 || true
journalctl -u "$UNIT" -n 100 --no-pager >&2 || true
exit 1
