#!/usr/bin/env bash
# Install Hermes' managed Node runtime and browser tools on the Hyacinth CT (infra#901),
# pinned to what CT113 runs: Node in $HERMES_HOME/node (git-ignored, not backed up),
# agent-browser with its browser, camofox-browser. Hermes' own install.sh did this once,
# unpinned; this pins the top-level versions. npm dependencies and Chrome may still vary.
# Idempotent: present versions are kept.
# The /root/.local/bin links point at /root/.hermes/node directly (never through the
# temporary pre-#903 /root/.local/state/hermes-runtime path).
# shellcheck disable=SC2029 # Validated values are intentionally expanded before remote pct execution.
set -euo pipefail

CTID="${HYACINTH_CTID:-136}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
NODE_VERSION=22.23.1
NODE_SHA256=9749e988f437343b7fa832c69ded82a312e41a03116d766797ac14f6f9eee578
AGENT_BROWSER_VERSION=0.26.0
CAMOFOX_VERSION=1.11.2

[[ "$CTID" =~ ^[0-9]+$ ]] || { echo "invalid HYACINTH_CTID" >&2; exit 2; }
printf '[hyacinth-hermes-node] Node %s, agent-browser %s, camofox-browser %s on CT %s\n' \
  "$NODE_VERSION" "$AGENT_BROWSER_VERSION" "$CAMOFOX_VERSION" "$CTID"

ssh -o BatchMode=yes -o ConnectTimeout=10 "$PROXMOX_NODE" \
  "pct exec ${CTID} -- bash -s -- '$NODE_VERSION' '$NODE_SHA256' '$AGENT_BROWSER_VERSION' '$CAMOFOX_VERSION'" <<'REMOTE'
set -euo pipefail
NODE_VERSION="$1" NODE_SHA256="$2" AB_VERSION="$3" CAMOFOX_VERSION="$4"
NODE_DIR=/root/.hermes/node
export PATH="$NODE_DIR/bin:$PATH"

if [ "$("$NODE_DIR/bin/node" --version 2>/dev/null || true)" = "v$NODE_VERSION" ]; then
  echo "node v$NODE_VERSION already installed"
else
  [ ! -e "$NODE_DIR" ] || { echo "$NODE_DIR holds another Node; refusing to replace it" >&2; exit 1; }
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  name="node-v$NODE_VERSION-linux-x64"
  curl -fsSL -o "$tmp/node.tar.xz" "https://nodejs.org/dist/v$NODE_VERSION/$name.tar.xz"
  echo "$NODE_SHA256  $tmp/node.tar.xz" | sha256sum -c --quiet
  tar -xJf "$tmp/node.tar.xz" -C "$tmp"
  mv "$tmp/$name" "$NODE_DIR"
  echo "installed node v$NODE_VERSION"
fi

pkg_version() { python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"])' "$NODE_DIR/lib/node_modules/$1/package.json" 2>/dev/null || true; }
want=""
[ "$(pkg_version agent-browser)" = "$AB_VERSION" ] || want="$want agent-browser@$AB_VERSION"
[ "$(pkg_version @askjo/camofox-browser)" = "$CAMOFOX_VERSION" ] || want="$want @askjo/camofox-browser@$CAMOFOX_VERSION"
if [ -n "$want" ]; then
  # shellcheck disable=SC2086 # Intentional word splitting of the package list.
  npm install -g --no-audit --no-fund $want
else
  echo "browser tools already installed"
fi
# Browser binary and its system libraries (apt); skipped when a browser is already present.
# agent-browser --with-deps shells out to sudo, absent on this root-only CT: its Debian
# list is declared here instead.
CHROME_DEPS="libxcb-shm0 libx11-xcb1 libx11-6 libxcb1 libxext6 libxrandr2 libxcomposite1 libxcursor1
  libxdamage1 libxfixes3 libxi6 libgtk-3-0t64 libpangocairo-1.0-0 libpango-1.0-0 libatk1.0-0t64
  libcairo-gobject2 libcairo2 libgdk-pixbuf-2.0-0 libxrender1 libasound2t64 libfreetype6 libfontconfig1
  libdbus-1-3 libnss3 libnspr4 libatk-bridge2.0-0t64 libdrm2 libxkbcommon0 libatspi2.0-0t64 libcups2t64
  libxshmfence1 libgbm1 fonts-noto-color-emoji fonts-noto-cjk fonts-freefont-ttf"
need=""
for p in $CHROME_DEPS; do dpkg -s "$p" >/dev/null 2>&1 || need="$need $p"; done
if [ -n "$need" ]; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -q
  # shellcheck disable=SC2086 # Intentional word splitting of the package list.
  apt-get install -y -q --no-install-recommends $need
fi
if [ -z "$(ls -A /root/.agent-browser/browsers 2>/dev/null)" ]; then
  agent-browser install
fi

mkdir -p /root/.local/bin
for c in node npm npx; do ln -sfn "$NODE_DIR/bin/$c" "/root/.local/bin/$c"; done
echo "node $(node --version), agent-browser $(pkg_version agent-browser), camofox-browser $(pkg_version @askjo/camofox-browser)"
REMOTE
