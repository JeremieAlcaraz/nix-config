#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "$ROOT/runtime-versions.conf"
SOURCE_ROOT="${MIMIBOOK_SOURCE_ROOT:-/srv/mimibook/repo}"
INSTALL_ROOT="${MIMIBOOK_INSTALL_ROOT:-/opt/infra/mimibook}"
BIN_DIR="$INSTALL_ROOT/bin"
NODE_ROOT="$INSTALL_ROOT/node"
CACHE_ROOT="${MIMIBOOK_CACHE_ROOT:-/var/cache/mimibook}"
STATE_ROOT="${MIMIBOOK_DATA_ROOT:-/var/lib/mimibook}"
MARKER="$SOURCE_ROOT/.MIMIBOOK_MUTAGEN_MIRROR"

[[ "$(id -u)" == 0 ]] || { echo "install-runtime must run as root" >&2; exit 1; }
[[ -f "$MARKER" ]] || { echo "refusing runtime convergence without $MARKER" >&2; exit 1; }
[[ "$(stat -c '%U:%G:%a' "$MARKER")" == root:mimibook:444 ]] || { echo "unsafe Mimibook mirror marker" >&2; exit 1; }
[[ -f "$SOURCE_ROOT/process-compose.mimibook.yaml" ]] || { echo "missing canonical live profile in mirror" >&2; exit 1; }
[[ -f "$SOURCE_ROOT/pnpm-lock.yaml" ]] || { echo "missing pnpm lockfile in mirror" >&2; exit 1; }

python3 "$ROOT/check-package-managers.py" "$SOURCE_ROOT" "$PNPM_VERSION"
install -d -m 0755 -o root -g root "$INSTALL_ROOT" "$BIN_DIR"
install -d -m 0750 -o mimibook -g mimibook "$CACHE_ROOT" "$STATE_ROOT"

apt-get update >/dev/null
DEBIAN_FRONTEND=noninteractive apt-get install -y \
  ca-certificates curl xz-utils python3 poppler-utils fontconfig procps iproute2 >/tmp/mimibook-runtime-apt.log 2>&1

tmp="$(mktemp -d)"
cleanup() { rm -rf "$tmp"; }
trap cleanup EXIT

node_archive="node-v${NODE_VERSION}-linux-x64.tar.xz"
if [[ ! -x "$NODE_ROOT/bin/node" ]] || [[ "$("$NODE_ROOT/bin/node" --version 2>/dev/null || true)" != "v$NODE_VERSION" ]]; then
  curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/${node_archive}" -o "$tmp/$node_archive"
  printf '%s  %s\n' "$NODE_LINUX_X64_SHA256" "$tmp/$node_archive" | sha256sum -c --status
  tar -xJf "$tmp/$node_archive" -C "$tmp"
  rm -rf "$NODE_ROOT"
  mv "$tmp/node-v${NODE_VERSION}-linux-x64" "$NODE_ROOT"
  chown -R root:root "$NODE_ROOT"
fi

process_archive="process-compose_linux_amd64.tar.gz"
process_compose_output="$("$BIN_DIR/process-compose" version 2>&1 || true)"
if [[ ! -x "$BIN_DIR/process-compose" ]] || [[ "$process_compose_output" != *"v$PROCESS_COMPOSE_VERSION"* ]]; then
  curl -fsSL "https://github.com/F1bonacc1/process-compose/releases/download/v${PROCESS_COMPOSE_VERSION}/${process_archive}" -o "$tmp/$process_archive"
  printf '%s  %s\n' "$PROCESS_COMPOSE_LINUX_AMD64_SHA256" "$tmp/$process_archive" | sha256sum -c --status
  tar -xzf "$tmp/$process_archive" -C "$tmp"
  install -m 0755 "$tmp/process-compose" "$BIN_DIR/process-compose"
fi

typst_archive="typst-x86_64-unknown-linux-musl.tar.xz"
just_archive="just-${JUST_VERSION}-x86_64-unknown-linux-musl.tar.gz"
if [[ ! -x "$BIN_DIR/just" ]] || [[ "$("$BIN_DIR/just" --version 2>/dev/null || true)" != "just $JUST_VERSION" ]]; then
  curl -fsSL "https://github.com/casey/just/releases/download/${JUST_VERSION}/${just_archive}" -o "$tmp/$just_archive"
  printf '%s  %s\n' "$JUST_LINUX_AMD64_SHA256" "$tmp/$just_archive" | sha256sum -c --status
  mkdir -p "$tmp/just"
  tar -xzf "$tmp/$just_archive" -C "$tmp/just"
  install -m 0755 "$tmp/just/just" "$BIN_DIR/just"
fi

pandoc_archive="pandoc-${PANDOC_VERSION}-linux-amd64.tar.gz"
if [[ ! -x "$BIN_DIR/pandoc" ]] || [[ "$("$BIN_DIR/pandoc" --version 2>/dev/null | head -1 || true)" != "pandoc $PANDOC_VERSION" ]]; then
  curl -fsSL "https://github.com/jgm/pandoc/releases/download/${PANDOC_VERSION}/${pandoc_archive}" -o "$tmp/$pandoc_archive"
  printf '%s  %s\n' "$PANDOC_LINUX_AMD64_SHA256" "$tmp/$pandoc_archive" | sha256sum -c --status
  tar -xzf "$tmp/$pandoc_archive" -C "$tmp"
  install -m 0755 "$tmp/pandoc-${PANDOC_VERSION}/bin/pandoc" "$BIN_DIR/pandoc"
fi

if [[ ! -x "$BIN_DIR/typst" ]] || [[ "$("$BIN_DIR/typst" --version 2>/dev/null || true)" != "typst $TYPST_VERSION"* ]]; then
  curl -fsSL "https://github.com/typst/typst/releases/download/v${TYPST_VERSION}/${typst_archive}" -o "$tmp/$typst_archive"
  printf '%s  %s\n' "$TYPST_LINUX_X64_SHA256" "$tmp/$typst_archive" | sha256sum -c --status
  tar -xJf "$tmp/$typst_archive" -C "$tmp"
  install -m 0755 "$tmp/typst-x86_64-unknown-linux-musl/typst" "$BIN_DIR/typst"
fi

# Corepack resolves packageManager from cwd, including for --version.
cd "$SOURCE_ROOT"
export PATH="$NODE_ROOT/bin:$BIN_DIR:$PATH"
export COREPACK_HOME="$CACHE_ROOT/corepack"
bash "$ROOT/converge-cache.sh"
corepack enable
runuser -u mimibook -- env HOME=/srv/mimibook PATH="$PATH" COREPACK_HOME="$COREPACK_HOME" \
  "$NODE_ROOT/bin/corepack" prepare "pnpm@$PNPM_VERSION" --activate >/dev/null

# The product profile intentionally uses login shells. Debian's /etc/profile
# resets PATH, so expose only the pinned tools through root-owned local links.
for tool in node corepack pnpm pnpx; do
  ln -sfn "$NODE_ROOT/bin/$tool" "/usr/local/bin/$tool"
done
for tool in just pandoc typst; do
  ln -sfn "$BIN_DIR/$tool" "/usr/local/bin/$tool"
done

# shellcheck disable=SC2016 # Positional arguments are expanded by the target user's shell.
runuser -u mimibook -- env \
  HOME=/srv/mimibook \
  PATH="$PATH" \
  COREPACK_HOME="$COREPACK_HOME" \
  NPM_CONFIG_USERCONFIG="$ROOT/npmrc.public" \
  CI=true \
  sh -c 'cd "$1" && exec pnpm install --frozen-lockfile --store-dir "$2"' \
  sh "$SOURCE_ROOT" "$CACHE_ROOT/pnpm-store"
# A fresh mirror intentionally has no ignored build/ outputs. Compile each
# declarative book before the product live-preparation command consumes its registry.
# shellcheck disable=SC2016 # Positional arguments are expanded by the target user's shell.
runuser -u mimibook -- env \
  HOME=/srv/mimibook \
  PATH="$PATH" \
  COREPACK_HOME="$COREPACK_HOME" \
  NPM_CONFIG_USERCONFIG="$ROOT/npmrc.public" \
  pnpm_config_store_dir="$CACHE_ROOT/pnpm-store" \
  CI=true \
  MIMIBOOK_DATA_ROOT="$STATE_ROOT" \
  PDF_REVIEW_CHAT_ENABLED=false \
  sh -c 'set -eu; cd "$1"; pnpm --dir packages/book-project run build; for manifest in books/*/book.yaml; do book_root=${manifest%/book.yaml}; node packages/book-project/dist/src/cli.js compile --book-root "$book_root" --output-root build; done; exec python3 scripts/prepare_mimibook_runtime.py --live' \
  sh "$SOURCE_ROOT"

verify_equal() {
  local label="$1" expected="$2" actual="$3"
  [[ "$actual" == "$expected" ]] || { echo "$label version mismatch: expected '$expected', got '$actual'" >&2; exit 1; }
}
verify_equal Node "v$NODE_VERSION" "$("$NODE_ROOT/bin/node" --version)"
verify_equal pnpm "$PNPM_VERSION" "$(runuser -u mimibook -- env HOME=/srv/mimibook PATH="$PATH" COREPACK_HOME="$COREPACK_HOME" "$NODE_ROOT/bin/pnpm" --version)"
process_compose_output="$("$BIN_DIR/process-compose" version 2>&1)"
[[ "$process_compose_output" == *"v$PROCESS_COMPOSE_VERSION"* ]] || { echo "Process Compose version mismatch" >&2; exit 1; }
verify_equal just "just $JUST_VERSION" "$("$BIN_DIR/just" --version)"
typst_output="$("$BIN_DIR/typst" --version)"
[[ "$typst_output" == "typst $TYPST_VERSION"* ]] || { echo "Typst version mismatch: $typst_output" >&2; exit 1; }
pandoc_output="$("$BIN_DIR/pandoc" --version)"
verify_equal Pandoc "pandoc $PANDOC_VERSION" "${pandoc_output%%$'\n'*}"
poppler_output="$(pdftoppm -v 2>&1)"
[[ "${poppler_output%%$'\n'*}" == "pdftoppm version $POPPLER_VERSION"* ]] || { echo "Poppler version mismatch: ${poppler_output%%$'\n'*}" >&2; exit 1; }
printf 'Mimibook live runtime dependencies converged\n'
