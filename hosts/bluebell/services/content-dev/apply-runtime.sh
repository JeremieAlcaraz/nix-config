#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO=/srv/j12zcontent/repo
APP="$REPO/apps/kiwifs"
UI="$APP/ui"
MARKER="$REPO/.CONTENT_DEV_MUTAGEN_MIRROR"
UNIT=content-dev.service

for file in content-dev.conf content-dev.service; do
  [[ -f "$ROOT/$file" ]] || { echo "missing runtime declaration: $file" >&2; exit 1; }
done
[[ -f "$MARKER" ]] || { echo "missing Mutagen runtime-mirror marker: $MARKER" >&2; exit 1; }
[[ "$(stat -c '%U:%G:%a' "$MARKER")" == root:contentdev:444 ]] || {
  echo "unsafe runtime-mirror marker ownership or mode" >&2
  exit 1
}
for file in "$APP/go.mod" "$APP/process-compose.j12z.yaml" "$APP/ui-dist.tar.gz" "$UI/package.json" "$UI/package-lock.json"; do
  [[ -f "$file" ]] || { echo "incomplete synchronized application mirror: $file" >&2; exit 1; }
done

tailscale_ip="$(tailscale ip -4 | head -1)"
[[ "$tailscale_ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || { echo "invalid Tailscale IPv4: $tailscale_ip" >&2; exit 1; }
runtime_env="$(mktemp)"
trap 'rm -f "$runtime_env"' EXIT
sed "s/__TAILSCALE_IPV4__/$tailscale_ip/g" "$ROOT/content-dev.conf" > "$runtime_env"
grep -Fq '__TAILSCALE_IPV4__' "$runtime_env" && { echo "unresolved runtime environment placeholder" >&2; exit 1; }

systemctl stop "$UNIT" 2>/dev/null || true
install -d -m 0755 -o contentdev -g contentdev \
  /var/cache/content-dev/go-build \
  /var/cache/content-dev/go-mod \
  /var/cache/content-dev/npm \
  /var/cache/content-dev/xdg \
  /var/lib/content-dev/go
install -m 0644 -o root -g root "$runtime_env" /etc/content-dev/content-dev.conf
install -m 0644 -o root -g root "$ROOT/content-dev.service" "/etc/systemd/system/$UNIT"

systemd-analyze verify "/etc/systemd/system/$UNIT"

run_as_contentdev() {
  runuser -u contentdev -- env \
    HOME=/srv/j12zcontent \
    PATH=/usr/local/bin:/usr/bin:/bin \
    GOCACHE=/var/cache/content-dev/go-build \
    GOMODCACHE=/var/cache/content-dev/go-mod \
    GOFLAGS=-p=1 \
    GOPATH=/var/lib/content-dev/go \
    npm_config_cache=/var/cache/content-dev/npm \
    XDG_CACHE_HOME=/var/cache/content-dev/xdg \
    "$@"
}

run_as_contentdev bash -c "cd '$APP' && go mod download && install -d -m 0755 ./tmp && go build -o ./tmp/kiwifs ."

npm_stamp=/var/lib/content-dev/npm-lock.sha256
lock_sha="$(sha256sum "$UI/package-lock.json" | awk '{print $1}')"
installed_sha="$(cat "$npm_stamp" 2>/dev/null || true)"
if [[ "$installed_sha" == "$lock_sha" && -r "$UI/node_modules/.package-lock.json" ]]; then
  echo "npm dependencies already converged for lock $lock_sha"
else
  if [[ -z "$installed_sha" && -r "$UI/node_modules/.package-lock.json" ]] \
    && run_as_contentdev bash -c "cd '$UI' && npm ls --depth=0 --no-audit --no-fund >/dev/null 2>&1"; then
    echo "adopting existing validated npm dependencies for lock $lock_sha"
  else
    run_as_contentdev bash -c "cd '$UI' && npm ci --no-audit --no-fund"
  fi
  printf '%s\n' "$lock_sha" | install -m 0644 -o contentdev -g contentdev /dev/stdin "$npm_stamp"
fi

run_as_contentdev bash -c \
  "rm -rf '$UI/dist'; install -d -m 0755 '$UI/dist'; tar -C '$UI/dist' -xzf '$APP/ui-dist.tar.gz'"
run_as_contentdev bash -c \
  "set -a; source /etc/content-dev/content-dev.conf; set +a; cd '$APP'; process-compose --no-server --dry-run -f process-compose.j12z.yaml"

systemctl daemon-reload
systemctl enable --now "$UNIT"

for _ in $(seq 1 180); do
  if systemctl is-active --quiet "$UNIT" \
    && curl --fail --silent --show-error --output /dev/null http://127.0.0.1:3333/health \
    && curl --fail --silent --show-error --output /dev/null "http://$tailscale_ip:5174/health"; then
    echo "content-dev runtime converged"
    exit 0
  fi
  sleep 1
done

systemctl status "$UNIT" --no-pager >&2 || true
journalctl -u "$UNIT" -n 100 --no-pager >&2 || true
exit 1
