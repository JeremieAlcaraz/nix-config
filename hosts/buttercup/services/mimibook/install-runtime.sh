#!/usr/bin/env bash
set -euo pipefail

NODE_VERSION="22.14.0"
NODE_ARCHIVE="node-v${NODE_VERSION}-linux-x64.tar.xz"
NODE_SHA256="69b09dba5c8dcb05c4e4273a4340db1005abeafe3927efda2bc5b249e80437ec"
NODE_ROOT="/opt/daisy-apps/mimibook/node"
TYPST_VERSION="0.13.1"
TYPST_ARCHIVE="typst-x86_64-unknown-linux-musl.tar.xz"
TYPST_SHA256="7d214bfeffc2e585dc422d1a09d2b144969421281e8c7f5d784b65fc69b5673f"

id mimibook >/dev/null 2>&1 || useradd --system --user-group --home-dir /var/lib/mimibook --shell /usr/sbin/nologin mimibook
install -d -o mimibook -g mimibook -m 0750 /var/lib/mimibook

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

if [[ ! -x "$NODE_ROOT/bin/node" ]] || [[ "$($NODE_ROOT/bin/node --version 2>/dev/null || true)" != "v$NODE_VERSION" ]]; then
  curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/${NODE_ARCHIVE}" -o "$tmp/$NODE_ARCHIVE"
  echo "$NODE_SHA256  $tmp/$NODE_ARCHIVE" | sha256sum -c -
  tar -xJf "$tmp/$NODE_ARCHIVE" -C "$tmp"
  rm -rf "$NODE_ROOT"
  mv "$tmp/node-v${NODE_VERSION}-linux-x64" "$NODE_ROOT"
  chown -R root:root "$NODE_ROOT"
fi

if [[ ! -x /usr/local/bin/typst ]] || [[ "$(/usr/local/bin/typst --version 2>/dev/null || true)" != "typst $TYPST_VERSION" ]]; then
  curl -fsSL "https://github.com/typst/typst/releases/download/v${TYPST_VERSION}/${TYPST_ARCHIVE}" -o "$tmp/$TYPST_ARCHIVE"
  echo "$TYPST_SHA256  $tmp/$TYPST_ARCHIVE" | sha256sum -c -
  tar -xJf "$tmp/$TYPST_ARCHIVE" -C "$tmp"
  install -m 0755 "$tmp/typst-x86_64-unknown-linux-musl/typst" /usr/local/bin/typst
fi

export PATH="$NODE_ROOT/bin:$PATH"
export CI=true
corepack pnpm install --frozen-lockfile
node --version | grep -qx "v$NODE_VERSION"
typst --version | grep -qx "typst $TYPST_VERSION"
