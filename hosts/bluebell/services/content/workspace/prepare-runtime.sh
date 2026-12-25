#!/usr/bin/env bash
# Prépare ce que content.service produit ou consomme hors du checkout : dépendances npm, UI
# embarquée, binaire Go. Idempotent, en root sur Bluebell. Ne touche ni au service ni aux contenus.
set -euo pipefail

APP=/srv/mimicontent/apps/kiwifs
UI="$APP/ui"
CACHE=/var/cache/content/workspace
DEPS="$CACHE/deps"

[[ "$(id -u)" == 0 && "$(hostname -s)" == bluebell ]] || { echo "run as root on bluebell" >&2; exit 1; }
[[ -d /srv/mimicontent/.git && "$(stat -c '%U' /srv/mimicontent)" == root ]] || { echo "missing root-owned checkout /srv/mimicontent" >&2; exit 1; }
for file in "$APP/go.mod" "$APP/process-compose.j12z.yaml" "$APP/ui-dist.tar.gz" "$UI/package.json" "$UI/package-lock.json" "$UI/.npmrc"; do
  [[ -f "$file" ]] || { echo "incomplete checkout: $file" >&2; exit 1; }
done

as_service() {
  runuser -u contentdev -- env HOME=/srv/j12zcontent PATH=/usr/local/bin:/usr/bin:/bin \
    GOCACHE=/var/cache/content/go-build GOMODCACHE=/var/cache/content/go-mod GOPATH=/var/lib/content/go \
    GOFLAGS='-p=1 -buildvcs=false' npm_config_cache=/var/cache/content/npm XDG_CACHE_HOME=/var/cache/content/xdg "$@"
}

# Points de montage dans le checkout ; tmp et node_modules sont ignorés par Git, dist/.gitkeep est suivi.
for directory in "$APP/tmp" "$UI/node_modules" "$UI/dist"; do
  [[ ! -L "$directory" ]] || { echo "unexpected symlink: $directory" >&2; exit 1; }
  [[ -d "$directory" ]] || install -d -m 0755 -o root -g root "$directory"
done
# État et verrou KiwiFS : le service monte ici ceux de /var/lib/content/runtime. Ignorés par Git.
KIWI=/srv/mimicontent/content/.kiwi
[[ -d "$KIWI" && ! -L "$KIWI/state" && ! -L "$KIWI/server.lock" ]] || { echo "unexpected content state: $KIWI" >&2; exit 1; }
install -d -m 0755 -o root -g root "$KIWI/state"
[[ -e "$KIWI/server.lock" ]] || install -m 0644 -o root -g root /dev/null "$KIWI/server.lock"
chown root:contentdev "$UI"
chmod 1775 "$UI"

install -d -m 0755 -o contentdev -g contentdev "$CACHE" "$CACHE/tmp" "$CACHE/dist" "$DEPS"

lock_sha="$(cat "$UI/package.json" "$UI/package-lock.json" "$UI/.npmrc" | sha256sum | awk '{print $1}')"
if [[ "$(cat "$DEPS/.lock.sha256" 2>/dev/null || true)" != "$lock_sha" || ! -r "$DEPS/node_modules/.package-lock.json" ]]; then
  rm -f "$DEPS/.lock.sha256"
  install -m 0644 -o contentdev -g contentdev "$UI/package.json" "$UI/package-lock.json" "$UI/.npmrc" "$DEPS/"
  as_service npm ci --prefix "$DEPS" --no-audit --no-fund
  printf '%s\n' "$lock_sha" | install -m 0644 -o contentdev -g contentdev /dev/stdin "$DEPS/.lock.sha256"
fi

dist_sha="$(sha256sum "$APP/ui-dist.tar.gz" | awk '{print $1}')"
if [[ "$(cat "$CACHE/.dist.sha256" 2>/dev/null || true)" != "$dist_sha" || ! -r "$CACHE/dist/index.html" ]]; then
  rm -f "$CACHE/.dist.sha256"
  find "$CACHE/dist" -mindepth 1 -delete
  as_service tar -C "$CACHE/dist" --no-same-owner -xzf "$APP/ui-dist.tar.gz"
  printf '%s\n' "$dist_sha" | install -m 0644 -o contentdev -g contentdev /dev/stdin "$CACHE/.dist.sha256"
fi

# Compile dans le cache : vérifie le build en root/contentdev et raccourcit la coupure.
as_service bash -c "cd '$APP' && go mod download && go build -o '$CACHE/tmp/kiwifs' ."
printf 'content runtime prepared outside the checkout (lock %s)\n' "${lock_sha:0:12}"
