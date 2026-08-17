#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
[[ "$MODE" == dry-run || "$MODE" == apply ]] || { echo "usage: $0 [dry-run|apply]" >&2; exit 2; }
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "$ROOT/runtime-versions.env"

INSTALL_ROOT="${CONTENT_DEV_SYNC_INSTALL_ROOT:-$HOME/.local/libexec/content-dev-sync}"
BIN_DIR="$INSTALL_ROOT/bin"
MUTAGEN_BIN="$BIN_DIR/mutagen"
AGENTS_ARCHIVE="$BIN_DIR/mutagen-agents.tar.gz"
URL="https://github.com/mutagen-io/mutagen/releases/download/v${MUTAGEN_VERSION}/mutagen_darwin_arm64_v${MUTAGEN_VERSION}.tar.gz"

cat <<EOF
Content development sync bootstrap
  mode:          $MODE
  version:       $MUTAGEN_VERSION
  source:        $URL
  install root:  $INSTALL_ROOT
  checksum:      $MUTAGEN_DARWIN_ARM64_SHA256
EOF

if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: no download or local installation was performed."
  exit 0
fi

[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || {
  echo "content-dev-sync supports only Darwin arm64 Marigold" >&2
  exit 1
}
for command in curl shasum tar; do
  command -v "$command" >/dev/null 2>&1 || { echo "missing command: $command" >&2; exit 1; }
done

if [[ -x "$MUTAGEN_BIN" && -f "$AGENTS_ARCHIVE" && "$($MUTAGEN_BIN version)" == "$MUTAGEN_VERSION" ]]; then
  echo "Mutagen $MUTAGEN_VERSION already converged at $MUTAGEN_BIN"
  exit 0
fi

workdir="$(mktemp -d)"
cleanup() { rm -rf "$workdir"; }
trap cleanup EXIT
archive="$workdir/mutagen.tar.gz"
unpack="$workdir/unpack"
mkdir -p "$unpack"
curl --fail --location --silent --show-error "$URL" --output "$archive"
printf '%s  %s\n' "$MUTAGEN_DARWIN_ARM64_SHA256" "$archive" | shasum -a 256 --check --status

tar -C "$unpack" -xzf "$archive"
[[ -x "$unpack/mutagen" && -f "$unpack/mutagen-agents.tar.gz" ]] || {
  echo "official archive is missing Mutagen runtime files" >&2
  exit 1
}
install -d -m 0755 "$BIN_DIR"
install -m 0755 "$unpack/mutagen" "$MUTAGEN_BIN"
install -m 0644 "$unpack/mutagen-agents.tar.gz" "$AGENTS_ARCHIVE"
[[ "$($MUTAGEN_BIN version)" == "$MUTAGEN_VERSION" ]] || { echo "installed Mutagen version mismatch" >&2; exit 1; }
printf 'Mutagen %s installed at %s\n' "$MUTAGEN_VERSION" "$MUTAGEN_BIN"
