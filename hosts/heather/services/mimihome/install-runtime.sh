#!/usr/bin/env bash
set -euo pipefail
trap 'printf "runtime install failed at line %s (exit %s)\n" "$LINENO" "$?" >&2' ERR

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "$ROOT/runtime-versions.conf"
SOURCE=/srv/mimihome/repo
INSTALL=/opt/infra/mimihome
MARKER="$SOURCE/.MIMIHOME_MUTAGEN_MIRROR"

[[ "$(id -u)" == 0 ]] || { echo "install-runtime must run as root" >&2; exit 1; }
for file in "$MARKER" "$SOURCE/package.json" "$SOURCE/pnpm-lock.yaml" "$SOURCE/process-compose.yaml"; do
  [[ -f "$file" ]] || { echo "invalid Mimihome runtime source: missing $file" >&2; exit 1; }
done
[[ "$(stat -c '%U:%G:%a' "$MARKER")" == root:mimihome:444 ]] || { echo "unsafe mirror marker" >&2; exit 1; }
grep -Fq "\"packageManager\": \"pnpm@$PNPM_VERSION\"" "$SOURCE/package.json" || {
  echo "packageManager must pin pnpm@$PNPM_VERSION" >&2
  exit 1
}

install -d -m 0755 -o root -g root "$INSTALL" "$INSTALL/bin" "$INSTALL/corepack"
install -d -m 0750 -o mimihome -g mimihome \
  /var/cache/mimihome \
  /var/cache/mimihome/node_modules \
  /var/cache/mimihome/pnpm-store \
  /var/lib/mimihome \
  /var/lib/mimihome/pocketbase \
  /var/lib/mimihome/runtime-migrations
install -d -m 0700 -o mimihome -g mimihome /var/lib/mimihome/agent

apt-get update >/dev/null
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ca-certificates curl xz-utils unzip jq >/dev/null

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
node_archive="node-v${NODE_VERSION}-linux-x64.tar.xz"
if [[ ! -x "$INSTALL/node/bin/node" ]] || [[ "$("$INSTALL/node/bin/node" --version 2>/dev/null || true)" != "v$NODE_VERSION" ]]; then
  curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/${node_archive}" -o "$tmp/$node_archive"
  printf '%s  %s\n' "$NODE_LINUX_X64_SHA256" "$tmp/$node_archive" | sha256sum -c --status
  tar -xJf "$tmp/$node_archive" -C "$tmp"
  rm -rf "$INSTALL/node"
  mv "$tmp/node-v${NODE_VERSION}-linux-x64" "$INSTALL/node"
fi

pc_archive=process-compose_linux_amd64.tar.gz
if [[ ! -x "$INSTALL/bin/process-compose" ]] || [[ "$("$INSTALL/bin/process-compose" version 2>&1 || true)" != *"v$PROCESS_COMPOSE_VERSION"* ]]; then
  curl -fsSL "https://github.com/F1bonacc1/process-compose/releases/download/v${PROCESS_COMPOSE_VERSION}/$pc_archive" -o "$tmp/$pc_archive"
  printf '%s  %s\n' "$PROCESS_COMPOSE_LINUX_AMD64_SHA256" "$tmp/$pc_archive" | sha256sum -c --status
  tar -xzf "$tmp/$pc_archive" -C "$tmp"
  install -m 0755 "$tmp/process-compose" "$INSTALL/bin/process-compose"
fi

pb_archive="pocketbase_${POCKETBASE_VERSION}_linux_amd64.zip"
if [[ ! -x "$INSTALL/bin/pocketbase" ]] || [[ "$("$INSTALL/bin/pocketbase" --version 2>/dev/null || true)" != "$POCKETBASE_VERSION" ]]; then
  curl -fsSL "https://github.com/pocketbase/pocketbase/releases/download/v${POCKETBASE_VERSION}/$pb_archive" -o "$tmp/$pb_archive"
  printf '%s  %s\n' "$POCKETBASE_LINUX_AMD64_SHA256" "$tmp/$pb_archive" | sha256sum -c --status
  unzip -qo "$tmp/$pb_archive" pocketbase -d "$tmp"
  install -m 0755 "$tmp/pocketbase" "$INSTALL/bin/pocketbase"
fi

(
  cd "$SOURCE"
  env PATH="$INSTALL/node/bin:/usr/bin:/bin" \
    "$INSTALL/node/bin/corepack" enable --install-directory "$INSTALL/node/bin"
  env \
    PATH="$INSTALL/node/bin:/usr/bin:/bin" \
    COREPACK_HOME="$INSTALL/corepack" \
    "$INSTALL/node/bin/corepack" prepare "pnpm@$PNPM_VERSION" --activate >/dev/null
)

if [[ -L "$SOURCE/node_modules" ]]; then
  [[ "$(readlink "$SOURCE/node_modules")" == /var/cache/mimihome/node_modules ]] || {
    echo "refusing unexpected node_modules symlink target" >&2
    exit 1
  }
  rm "$SOURCE/node_modules"
fi
rm -rf "$SOURCE/node_modules"
install -d -m 0750 -o mimihome -g mimihome "$SOURCE/node_modules"
if [[ ! -f /var/cache/mimihome/node_modules/tsx/dist/cli.mjs || ! -f /var/cache/mimihome/node_modules/vite/bin/vite.js ]]; then
  rm -rf /var/cache/mimihome/node_modules
  install -d -m 0750 -o mimihome -g mimihome /var/cache/mimihome/node_modules
fi

(
  cd "$SOURCE"
  runuser -u mimihome -- env \
    HOME=/var/lib/mimihome \
    PATH="$INSTALL/node/bin:$INSTALL/bin:/usr/bin:/bin" \
    COREPACK_HOME="$INSTALL/corepack" \
    NPM_CONFIG_USERCONFIG="$INSTALL/npmrc.public" \
    PNPM_STORE_DIR=/var/cache/mimihome/pnpm-store \
    CI=true \
    "$INSTALL/node/bin/pnpm" install \
      --modules-dir /var/cache/mimihome/node_modules \
      --prod=false \
      --frozen-lockfile \
      --ignore-scripts
)
if [[ ! -f /var/cache/mimihome/node_modules/tsx/dist/cli.mjs || ! -f /var/cache/mimihome/node_modules/vite/bin/vite.js ]]; then
  echo "external dependency layout is incomplete; bounded entries follow" >&2
  find /var/cache/mimihome/node_modules -maxdepth 2 -printf '%y %p -> %l\n' >&2
  exit 1
fi
cat >"$INSTALL/bin/tsx" <<'EOF'
#!/bin/sh
exec /opt/infra/mimihome/node/bin/node /var/cache/mimihome/node_modules/tsx/dist/cli.mjs "$@"
EOF
cat >"$INSTALL/bin/vite" <<'EOF'
#!/bin/sh
exec /opt/infra/mimihome/node/bin/node /var/cache/mimihome/node_modules/vite/bin/vite.js "$@"
EOF
chmod 0755 "$INSTALL/bin/tsx" "$INSTALL/bin/vite"
find "$SOURCE/node_modules" -mindepth 1 -delete
chown root:mimihome "$SOURCE/node_modules"
chmod 0755 "$SOURCE/node_modules"

chown -R root:root "$INSTALL"
chmod 0755 "$INSTALL" "$INSTALL/bin" "$INSTALL/node"
chmod 0750 /var/lib/mimihome /var/lib/mimihome/pocketbase /var/cache/mimihome
chmod 0700 /var/lib/mimihome/agent
chmod 0600 /var/lib/mimihome/agent/models.json /var/lib/mimihome/agent/settings.json
chown mimihome:mimihome /var/lib/mimihome/agent/models.json /var/lib/mimihome/agent/settings.json

"$INSTALL/node/bin/node" --version | grep -Fxq "v$NODE_VERSION"
(
  cd "$SOURCE"
  env PATH="$INSTALL/node/bin:/usr/bin:/bin" COREPACK_HOME="$INSTALL/corepack" \
    "$INSTALL/node/bin/pnpm" --version | grep -Fxq "$PNPM_VERSION"
)
[[ "$("$INSTALL/bin/process-compose" version 2>&1)" == *"v$PROCESS_COMPOSE_VERSION"* ]]
[[ "$("$INSTALL/bin/pocketbase" --version 2>&1)" == *"$POCKETBASE_VERSION"* ]]
printf 'Mimihome runtime dependencies installed without starting services or migrations.\n'
