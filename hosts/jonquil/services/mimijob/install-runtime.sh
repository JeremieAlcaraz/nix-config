#!/usr/bin/env bash
set -euo pipefail
trap 'printf "runtime install failed at line %s (exit %s)\n" "$LINENO" "$?" >&2' ERR

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "$ROOT/runtime-versions.conf"
SOURCE=/srv/mimijob/repo
INSTALL=/opt/infra/mimijob
DEPS_WORKSPACE=/var/cache/mimijob/deps-workspace
MARKER="$SOURCE/.MIMIJOB_MUTAGEN_MIRROR"

[[ "$(id -u)" == 0 ]] || { echo "install-runtime must run as root" >&2; exit 1; }
for file in "$MARKER" "$SOURCE/package.json" "$SOURCE/pnpm-lock.yaml" "$SOURCE/process-compose.yaml"; do
  [[ -f "$file" ]] || { echo "invalid Mimijob runtime source: missing $file" >&2; exit 1; }
done
[[ "$(stat -c '%U:%G:%a' "$MARKER")" == root:mimijob:444 ]] || { echo "unsafe mirror marker" >&2; exit 1; }
grep -Fq "\"packageManager\": \"pnpm@$PNPM_VERSION\"" "$SOURCE/package.json" || {
  echo "packageManager must pin pnpm@$PNPM_VERSION" >&2
  exit 1
}

install -d -m 0755 -o root -g root "$INSTALL" "$INSTALL/bin" "$INSTALL/corepack"
install -d -m 0750 -o mimijob -g mimijob \
  /var/cache/mimijob \
  /var/cache/mimijob/deps-workspace \
  /var/cache/mimijob/pnpm-store \
  /var/lib/mimijob \
  /var/lib/mimijob/pocketbase \
  /var/lib/mimijob/runtime-migrations
install -d -m 0700 -o mimijob -g mimijob /var/lib/mimijob/agent
[[ -z "$(find /var/lib/mimijob/runtime-migrations -mindepth 1 -print -quit)" ]] || {
  echo "runtime migrations directory must remain empty" >&2
  exit 1
}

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
  env PATH="$INSTALL/node/bin:/usr/bin:/bin" "$INSTALL/node/bin/corepack" enable --install-directory "$INSTALL/node/bin"
  env PATH="$INSTALL/node/bin:/usr/bin:/bin" COREPACK_HOME="$INSTALL/corepack" \
    "$INSTALL/node/bin/corepack" prepare "pnpm@$PNPM_VERSION" --activate >/dev/null
)

if [[ -L "$SOURCE/node_modules" ]]; then
  echo "refusing unexpected node_modules symlink" >&2
  exit 1
fi
rm -rf "$SOURCE/node_modules"
install -d -m 0750 -o mimijob -g mimijob "$SOURCE/node_modules"
install -m 0644 -o mimijob -g mimijob "$SOURCE/package.json" "$SOURCE/pnpm-lock.yaml" "$DEPS_WORKSPACE/"
if [[ ! -f "$DEPS_WORKSPACE/node_modules/tsx/dist/cli.mjs" || ! -f "$DEPS_WORKSPACE/node_modules/vite/bin/vite.js" ]]; then
  rm -rf "$DEPS_WORKSPACE/node_modules"
fi

(
  cd "$DEPS_WORKSPACE"
  runuser -u mimijob -- env \
    HOME=/var/lib/mimijob \
    PATH="$INSTALL/node/bin:$INSTALL/bin:/usr/bin:/bin" \
    COREPACK_HOME="$INSTALL/corepack" \
    NPM_CONFIG_USERCONFIG="$INSTALL/npmrc.public" \
    PNPM_STORE_DIR=/var/cache/mimijob/pnpm-store \
    CI=true \
    "$INSTALL/node/bin/pnpm" install --prod=false --frozen-lockfile --ignore-scripts
)
[[ -f "$DEPS_WORKSPACE/node_modules/tsx/dist/cli.mjs" ]]
[[ -f "$DEPS_WORKSPACE/node_modules/vite/bin/vite.js" ]]
cat >"$INSTALL/bin/tsx" <<'EOF'
#!/bin/sh
exec /opt/infra/mimijob/node/bin/node /var/cache/mimijob/deps-workspace/node_modules/tsx/dist/cli.mjs "$@"
EOF
cat >"$INSTALL/bin/vite" <<'EOF'
#!/bin/sh
exec /opt/infra/mimijob/node/bin/node /var/cache/mimijob/deps-workspace/node_modules/vite/bin/vite.js "$@"
EOF
chmod 0755 "$INSTALL/bin/tsx" "$INSTALL/bin/vite"
find "$SOURCE/node_modules" -mindepth 1 -delete
chown root:mimijob "$SOURCE/node_modules"
chmod 0755 "$SOURCE/node_modules"

chown -R root:root "$INSTALL"
chmod 0755 "$INSTALL" "$INSTALL/bin" "$INSTALL/node"
chmod 0750 /var/lib/mimijob /var/lib/mimijob/pocketbase /var/lib/mimijob/runtime-migrations /var/cache/mimijob
chmod 0700 /var/lib/mimijob/agent
if [[ -e /var/lib/mimijob/agent/auth.json ]]; then
  [[ -f /var/lib/mimijob/agent/auth.json && ! -L /var/lib/mimijob/agent/auth.json ]] || {
    echo "refusing unsafe persistent Pi auth path" >&2
    exit 1
  }
  jq -e 'type == "object" and length == 0' /var/lib/mimijob/agent/auth.json >/dev/null || {
    echo "refusing to delete non-empty persistent Pi auth state" >&2
    exit 1
  }
  rm -f /var/lib/mimijob/agent/auth.json
fi
chmod 0600 /var/lib/mimijob/agent/models.json /var/lib/mimijob/agent/settings.json
chown mimijob:mimijob /var/lib/mimijob/agent/models.json /var/lib/mimijob/agent/settings.json

"$INSTALL/node/bin/node" --version | grep -Fxq "v$NODE_VERSION"
(
  cd "$SOURCE"
  env PATH="$INSTALL/node/bin:/usr/bin:/bin" COREPACK_HOME="$INSTALL/corepack" \
    "$INSTALL/node/bin/pnpm" --version | grep -Fxq "$PNPM_VERSION"
)
[[ "$("$INSTALL/bin/process-compose" version 2>&1)" == *"v$PROCESS_COMPOSE_VERSION"* ]]
[[ "$("$INSTALL/bin/pocketbase" --version 2>&1)" == *"$POCKETBASE_VERSION"* ]]
printf 'Mimijob runtime dependencies installed without starting services or migrations.\n'
