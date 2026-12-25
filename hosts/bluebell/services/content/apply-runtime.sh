#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO=/srv/j12zcontent/repo
APP="$REPO/apps/kiwifs"
UI="$APP/ui"
MARKER="$REPO/.CONTENT_MUTAGEN_MIRROR"
CONTENT_WORKSPACE=/var/lib/content/repo
CONTENT_ROOT="$CONTENT_WORKSPACE/content"
UNIT=content.service

# Après la bascule sur /srv/mimicontent, cette version réinstallerait l'ancien miroir.
[[ "$(systemctl show "$UNIT" -p WorkingDirectory --value 2>/dev/null || true)" != /srv/mimicontent/apps/kiwifs ]] || {
  echo "content already serves /srv/mimicontent; use just mimicontent-cutover" >&2
  exit 1
}

for file in content.conf content.service git-workspace.sh .CONTENT_GIT_WORKSPACE; do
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
CONTENT_WORKSPACE_MARKER_SOURCE="$ROOT/.CONTENT_GIT_WORKSPACE" "$ROOT/git-workspace.sh" check

if grep -Fq '__TAILSCALE_IPV4__' "$ROOT/content.conf"; then
  echo "content must use loopback behind svc:content" >&2
  exit 1
fi

systemctl stop "$UNIT" 2>/dev/null || true
install -d -m 0755 -o contentdev -g contentdev \
  /var/cache/content/go-build \
  /var/cache/content/go-mod \
  /var/cache/content/npm \
  /var/cache/content/xdg \
  /var/lib/content/go \
  /var/lib/content/runtime \
  /var/lib/content/runtime/kiwi-state \
  "$CONTENT_ROOT/.kiwi/state"
install -m 0644 -o contentdev -g contentdev /dev/null /var/lib/content/runtime/server.lock
install -m 0644 -o root -g root "$ROOT/content.conf" /etc/content/content.conf
install -m 0644 -o root -g root "$ROOT/content.service" "/etc/systemd/system/$UNIT"

systemd-analyze verify "/etc/systemd/system/$UNIT"

run_as_contentdev() {
  runuser -u contentdev -- env \
    HOME=/srv/j12zcontent \
    PATH=/usr/local/bin:/usr/bin:/bin \
    GOCACHE=/var/cache/content/go-build \
    GOMODCACHE=/var/cache/content/go-mod \
    GOFLAGS=-p=1 \
    GOPATH=/var/lib/content/go \
    npm_config_cache=/var/cache/content/npm \
    XDG_CACHE_HOME=/var/cache/content/xdg \
    "$@"
}

run_as_contentdev bash -c "cd '$APP' && go mod download && install -d -m 0755 ./tmp && go build -o ./tmp/kiwifs ."

npm_stamp=/var/lib/content/npm-lock.sha256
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
  "set -a; source /etc/content/content.conf; set +a; cd '$APP'; process-compose --no-server --dry-run -f process-compose.j12z.yaml"

systemctl daemon-reload
legacy_was_active=0
if systemctl is-active --quiet content-dev.service; then
  legacy_was_active=1
  systemctl stop content-dev.service
fi
rollback_legacy() {
  systemctl stop "$UNIT" 2>/dev/null || true
  if [[ "$legacy_was_active" == 1 ]]; then
    systemctl start content-dev.service 2>/dev/null || true
  fi
}
trap rollback_legacy ERR
systemctl enable --now "$UNIT"

for _ in $(seq 1 180); do
  if systemctl is-active --quiet "$UNIT" \
    && curl --fail --silent --show-error --output /dev/null http://127.0.0.1:3333/health \
    && curl --fail --silent --show-error --output /dev/null http://127.0.0.1:5174/health; then
    systemctl disable content-dev.service 2>/dev/null || true
    trap - ERR
    echo "content runtime converged"
    exit 0
  fi
  sleep 1
done

systemctl status "$UNIT" --no-pager >&2 || true
journalctl -u "$UNIT" -n 100 --no-pager >&2 || true
rollback_legacy
trap - ERR
exit 1
