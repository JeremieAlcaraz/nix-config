#!/usr/bin/env bash
# Install the pinned tirith Linux binary used by Hermes' command/URL security scan
# (security.tirith_enabled in hermes-settings) at $HERMES_HOME/bin/tirith (infra#901).
# Hermes would otherwise download the *latest* release itself; CT113 even carried a macOS
# binary copied from Marigold (Exec format error, so fail-open = no scan at all).
# Pinned release asset SHA-256 (from the release checksums.txt) and extracted binary SHA-256.
# Idempotent: the pinned binary is left untouched. An existing non-ELF/non-Linux file is
# moved aside to bin/tirith.invalid-<UTC>; any other unexpected binary is refused.
# shellcheck disable=SC2029 # Validated values are intentionally expanded before remote pct execution.
set -euo pipefail

CTID="${HYACINTH_CTID:-136}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
TIRITH_VERSION=0.5.0
TIRITH_ASSET=tirith-x86_64-unknown-linux-gnu.tar.gz
TIRITH_ASSET_SHA256=e2a87b1fbb967e8d37bc9c3c19bcd97f7979c9253e2f600d9293fce4d86d07ce
TIRITH_BINARY_SHA256=f85be2e601d26e2995bc85c9df7a85a2fff141f7166153b7e0f82a037a2a8835

[[ "$CTID" =~ ^[0-9]+$ ]] || { echo "invalid HYACINTH_CTID" >&2; exit 2; }
printf '[hyacinth-tirith] tirith %s on CT %s\n' "$TIRITH_VERSION" "$CTID"

ssh -o BatchMode=yes -o ConnectTimeout=10 "$PROXMOX_NODE" \
  "pct exec ${CTID} -- bash -s -- '$TIRITH_VERSION' '$TIRITH_ASSET' '$TIRITH_ASSET_SHA256' '$TIRITH_BINARY_SHA256'" <<'REMOTE'
set -euo pipefail
VERSION="$1" ASSET="$2" ASSET_SHA="$3" BIN_SHA="$4"
BIN_DIR=/root/.hermes/bin
DEST="$BIN_DIR/tirith"

if [ -e "$DEST" ] && [ "$(sha256sum "$DEST" | cut -d' ' -f1)" = "$BIN_SHA" ]; then
  echo "tirith $VERSION already installed"
  exit 0
fi
if [ -e "$DEST" ] || [ -L "$DEST" ]; then
  [ ! -L "$DEST" ] || { echo "$DEST is a symlink; refusing" >&2; exit 1; }
  # A Linux ELF we did not pin is someone else's choice: never replace it silently.
  if head -c 4 "$DEST" | od -An -c | tr -d ' ' | grep -q '^177ELF$'; then
    echo "$DEST is an unpinned Linux binary; refusing to replace it" >&2; exit 1
  fi
  aside="$DEST.invalid-$(date -u +%Y%m%dT%H%M%SZ)"
  mv "$DEST" "$aside"
  echo "moved non-Linux tirith aside to $aside"
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
curl -fsSL -o "$tmp/$ASSET" "https://github.com/sheeki03/tirith/releases/download/v$VERSION/$ASSET"
echo "$ASSET_SHA  $tmp/$ASSET" | sha256sum -c --quiet
tar -xzf "$tmp/$ASSET" -C "$tmp" tirith
echo "$BIN_SHA  $tmp/tirith" | sha256sum -c --quiet
mkdir -p "$BIN_DIR"
install -m 0755 "$tmp/tirith" "$BIN_DIR/.tirith.new"
mv "$BIN_DIR/.tirith.new" "$DEST"
# Clear a stale Hermes auto-install failure marker so the pinned binary is used at once.
rm -f /root/.hermes/.tirith-install-failed
"$DEST" --version
REMOTE
