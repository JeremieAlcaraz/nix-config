#!/usr/bin/env bash
set -euo pipefail
if [[ "$(systemctl show mimirelation.service --property=WorkingDirectory --value 2>/dev/null || true)" =~ ^/srv/((jasmine-pi-dev|mimirelation-dev)/(repo|mimirelation)|mimirelation)$ ]]; then
  echo 'Remote Git runtime active: legacy mirror installer refused; use the infra#856 workspace workflow.' >&2
  exit 1
fi
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "$ROOT/runtime-versions.conf"
SOURCE=/srv/mimirelation/repo
INSTALL=/opt/infra/mimirelation
MARKER="$SOURCE/.MIMIRELATION_MUTAGEN_MIRROR"
[[ "$(id -u)" == 0 && -f "$MARKER" && -f "$SOURCE/process-compose.mimirelation.yml" && -f "$SOURCE/package-lock.json" ]] || { echo 'invalid MimiRelation runtime source' >&2; exit 1; }
[[ "$(stat -c '%U:%G:%a' "$MARKER")" == root:mimirelation:444 ]] || { echo 'unsafe mirror marker' >&2; exit 1; }
install -d -m 0755 -o root -g root "$INSTALL/bin"
install -d -m 0750 -o mimirelation -g mimirelation /var/cache/mimirelation /var/lib/mimirelation/pb_data /var/lib/mimirelation/runtime
apt-get update >/dev/null
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ca-certificates curl xz-utils unzip jq sqlite3 >/dev/null
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
node_archive="node-v${NODE_VERSION}-linux-x64.tar.xz"
if [[ ! -x "$INSTALL/node/bin/node" ]] || [[ "$("$INSTALL/node/bin/node" --version 2>/dev/null || true)" != "v$NODE_VERSION" ]]; then
 curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/${node_archive}" -o "$tmp/$node_archive"; printf '%s  %s\n' "$NODE_LINUX_X64_SHA256" "$tmp/$node_archive" | sha256sum -c --status; tar -xJf "$tmp/$node_archive" -C "$tmp"; rm -rf "$INSTALL/node"; mv "$tmp/node-v${NODE_VERSION}-linux-x64" "$INSTALL/node";
fi
pc=process-compose_linux_amd64.tar.gz
if [[ ! -x "$INSTALL/bin/process-compose" ]] || [[ "$("$INSTALL/bin/process-compose" version 2>&1)" != *"v$PROCESS_COMPOSE_VERSION"* ]]; then
 curl -fsSL "https://github.com/F1bonacc1/process-compose/releases/download/v${PROCESS_COMPOSE_VERSION}/$pc" -o "$tmp/$pc"; printf '%s  %s\n' "$PROCESS_COMPOSE_LINUX_AMD64_SHA256" "$tmp/$pc" | sha256sum -c --status; tar -xzf "$tmp/$pc" -C "$tmp"; install -m 0755 "$tmp/process-compose" "$INSTALL/bin/process-compose";
fi
if [[ ! -x "$INSTALL/bin/pocketbase" ]] || [[ "$("$INSTALL/bin/pocketbase" --version 2>/dev/null || true)" != "$POCKETBASE_VERSION" ]]; then
 zip="pocketbase_${POCKETBASE_VERSION}_linux_amd64.zip"; curl -fsSL "https://github.com/pocketbase/pocketbase/releases/download/v${POCKETBASE_VERSION}/$zip" -o "$tmp/$zip"; unzip -qo "$tmp/$zip" pocketbase -d "$tmp"; install -m 0755 "$tmp/pocketbase" "$INSTALL/bin/pocketbase";
fi
chown -R root:root "$INSTALL"
for tool in node npm npx corepack; do ln -sfn "$INSTALL/node/bin/$tool" "/usr/local/bin/$tool"; done
# shellcheck disable=SC2016
runuser -u mimirelation -- env HOME=/var/lib/mimirelation PATH="$INSTALL/node/bin:$INSTALL/bin:/usr/bin:/bin" npm_config_cache=/var/cache/mimirelation/npm CI=true sh -c 'cd "$1" && npm ci --ignore-scripts' sh "$SOURCE"
"$INSTALL/node/bin/node" --version | grep -Fxq "v$NODE_VERSION"
[[ "$("$INSTALL/bin/process-compose" version 2>&1)" == *"v$PROCESS_COMPOSE_VERSION"* ]]
[[ "$("$INSTALL/bin/pocketbase" --version 2>&1)" == *"$POCKETBASE_VERSION"* ]]
