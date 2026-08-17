#!/usr/bin/env bash
set -euo pipefail

APP_DIR="${CONTENT_APP_DIR:-/opt/daisy-apps/content}"
BIN_DIR="${CONTENT_BIN_DIR:-${APP_DIR}/bin}"
RELEASE_DIR="${CONTENT_CODE_RELEASE_DIR:-${BIN_DIR}/releases}"
SERVICE_NAME="${CONTENT_SERVICE_NAME:-content.service}"
VERSION=""
COMMIT=""
EXPECTED_SHA=""
BINARY=""

fail() { printf '[content-code-release] ERROR: %s\n' "$*" >&2; exit 1; }
usage() { echo "usage: content-code-release-activate.sh --version VERSION --commit SHA --sha256 SHA256 --binary PATH" >&2; exit 2; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version) VERSION="${2:-}"; shift 2 ;;
    --commit) COMMIT="${2:-}"; shift 2 ;;
    --sha256) EXPECTED_SHA="${2:-}"; shift 2 ;;
    --binary) BINARY="${2:-}"; shift 2 ;;
    *) usage ;;
  esac
done
[[ "$VERSION" =~ ^[A-Za-z0-9._-]+$ ]] || fail "invalid release version"
[[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || fail "commit must be a full lowercase Git SHA"
[[ "$EXPECTED_SHA" =~ ^[0-9a-f]{64}$ ]] || fail "sha256 must be a lowercase SHA-256"
[[ -f "$BINARY" ]] || fail "missing uploaded binary: $BINARY"
[[ -x "$BINARY" ]] || chmod 0755 "$BINARY"

actual_sha="$(sha256sum "$BINARY" | awk '{print $1}')"
[[ "$actual_sha" == "$EXPECTED_SHA" ]] || fail "uploaded binary checksum mismatch"
"$BINARY" --version | grep -Fq "$VERSION" || fail "uploaded binary version mismatch"

mkdir -p "$RELEASE_DIR"
release="$RELEASE_DIR/$VERSION"
tmp="$RELEASE_DIR/.$VERSION.tmp.$$"
rm -rf "$tmp"
install -m 0755 "$BINARY" "$tmp"
printf '%s\n' "commit=$COMMIT" "version=$VERSION" "sha256=$EXPECTED_SHA" > "$tmp.buildinfo"
mv -f "$tmp" "$release"
mv -f "$tmp.buildinfo" "$release.buildinfo"

atomic_symlink() {
  local target="$1" link="$2"
  python3 - "$target" "$link" <<'PYLINK'
import os, sys

target, link = sys.argv[1:]
tmp = f"{link}.tmp.{os.getpid()}"
try:
    os.unlink(tmp)
except FileNotFoundError:
    pass
os.symlink(target, tmp)
os.replace(tmp, link)
PYLINK
}

previous="$(readlink -f "$BIN_DIR/kiwifs" 2>/dev/null || true)"
atomic_symlink "$release" "$BIN_DIR/kiwifs"

wait_for_app() {
  for _ in $(seq 1 60); do
    if curl -m 2 -fsS "http://127.0.0.1:3011/api/kiwi/tree" >/dev/null && curl -m 2 -fsS "http://127.0.0.1:3011/" | grep -Fq 'MimiContent'; then
      return 0
    fi
    sleep 1
  done
  return 1
}

if ! systemctl restart "$SERVICE_NAME" || ! wait_for_app; then
  systemctl status "$SERVICE_NAME" --no-pager --lines=80 >&2 || true
  journalctl -u "$SERVICE_NAME" --no-pager -n 80 >&2 || true
  if [[ -n "$previous" && -f "$previous" ]]; then
    atomic_symlink "$previous" "$BIN_DIR/kiwifs"
    systemctl restart "$SERVICE_NAME" || true
  fi
  fail "new KiwiFS release failed API/UI smoke; previous binary restored"
fi

printf '{"commit":"%s","version":"%s","sha256":"%s","active":true}\n' "$COMMIT" "$VERSION" "$EXPECTED_SHA" > "$BIN_DIR/kiwifs-active-release.json"
printf 'content code release active: %s (%s)\n' "$VERSION" "$COMMIT"
