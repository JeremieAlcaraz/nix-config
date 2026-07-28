#!/usr/bin/env bash
set -euo pipefail

VERSION="${ACT_RUNNER_VERSION:-0.2.12}"
SHA256="${ACT_RUNNER_SHA256:-be020ea42303598dd7f0908675ddd7ce4a753eafecc5efe44ca96a22e34ba11e}"
URL="https://dl.gitea.com/act_runner/${VERSION}/act_runner-${VERSION}-linux-amd64"
DEST="${ACT_RUNNER_DEST:-/usr/local/bin/act_runner}"

tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT
curl --fail --silent --show-error --location "$URL" --output "$tmp"
actual="$(sha256sum "$tmp" | awk '{print $1}')"
[[ "$actual" == "$SHA256" ]] || {
  echo "act_runner checksum mismatch: expected $SHA256, got $actual" >&2
  exit 1
}
install -m 0755 "$tmp" "$DEST"
"$DEST" --version
