#!/usr/bin/env bash
set -euo pipefail

CTID="${HYACINTH_CTID:-113}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
SOURCE_DIR="${HYACINTH_PLANNOTATOR_SOURCE_DIR:-~/code/plannotator}"
TARGET="${HYACINTH_PLANNOTATOR_TARGET:-bun-linux-x64}"
REMOTE_BIN="${HYACINTH_PLANNOTATOR_BIN:-/usr/local/bin/plannotator}"
REMOTE_INFO="${HYACINTH_PLANNOTATOR_BUILD_INFO:-/usr/local/share/plannotator/build-info}"
SKIP_UI_BUILD="${HYACINTH_PLANNOTATOR_SKIP_UI_BUILD:-0}"

log() { printf '[hyacinth-plannotator] %s\n' "$*"; }
fail() { printf '[hyacinth-plannotator] ERROR: %s\n' "$*" >&2; exit 1; }

pct_sh() {
  local script="$1"
  ssh "$PROXMOX_NODE" "pct exec ${CTID} -- sh -lc $(printf '%q' "$script")"
}

[ -d "$SOURCE_DIR" ] || fail "Plannotator source directory not found: $SOURCE_DIR"
command -v bun >/dev/null 2>&1 || fail "bun is required on the deploy host"
ssh "$PROXMOX_NODE" "pct status ${CTID} | grep -q 'status: running'" || fail "CT ${CTID} is not running on ${PROXMOX_NODE}"

build_dir="$(mktemp -d)"
cleanup() { rm -rf "$build_dir"; }
trap cleanup EXIT

log "building Plannotator from ${SOURCE_DIR} for ${TARGET}"
(
  cd "$SOURCE_DIR"
  if [ "$SKIP_UI_BUILD" != "1" ]; then
    bun run --cwd apps/review build
    bun run build:hook
  else
    log "HYACINTH_PLANNOTATOR_SKIP_UI_BUILD=1 set; reusing existing dist assets"
  fi
  bun build apps/hook/server/index.ts --compile --target="$TARGET" --outfile="$build_dir/plannotator"
)
chmod 0755 "$build_dir/plannotator"
# Avoid macOS extended attributes becoming pax headers that noisy Linux tar
# reports as unknown when extracting through pct exec.
if command -v xattr >/dev/null 2>&1; then
  xattr -c "$build_dir/plannotator" 2>/dev/null || true
fi

version="$(cd "$SOURCE_DIR" && node -p 'require("./package.json").version')"
git_ref="$(cd "$SOURCE_DIR" && git rev-parse --short HEAD 2>/dev/null || echo unknown)"
built_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
cat > "$build_dir/build-info" <<EOF
source=$SOURCE_DIR
version=$version
git_ref=$git_ref
target=$TARGET
built_at=$built_at
EOF

log "installing ${REMOTE_BIN} in CT ${CTID}"
COPYFILE_DISABLE=1 tar --format ustar -C "$build_dir" -czf - plannotator build-info | ssh "$PROXMOX_NODE" \
  "pct exec ${CTID} -- sh -lc 'set -e; tmp=\$(mktemp -d); tar -xzf - -C \"\$tmp\"; install -m 0755 \"\$tmp/plannotator\" \"${REMOTE_BIN}\"; mkdir -p \"$(dirname "$REMOTE_INFO")\"; install -m 0644 \"\$tmp/build-info\" \"${REMOTE_INFO}\"; rm -rf \"\$tmp\"; rm -f /usr/local/bin/plannotator-test'"

log "validating installed CLI"
pct_sh "set -e
  command -v '$REMOTE_BIN' >/dev/null
  '$REMOTE_BIN' --help | grep -q 'plannotator annotate'
  '$REMOTE_BIN' --version >/dev/null
"

log "installed $REMOTE_BIN"
