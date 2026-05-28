#!/usr/bin/env bash
set -euo pipefail

export COPYFILE_DISABLE=1

CTID="${HYACINTH_CTID:-113}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
SOURCE_DIR="${HYACINTH_SOURCE_DIR:-~/code/agents/harness/hermes}"
DEST_DIR="${HYACINTH_DEST_DIR:-/root/c/agents/harness/hermes}"
EXCLUDE_FILE="${HYACINTH_EXCLUDE_FILE:-hosts/hyacinth/hermes-runtime.exclude}"
DRY_RUN=0

usage() {
  cat <<'EOF'
Usage: hosts/hyacinth/scripts/sync-runtime.sh [--dry-run]

Synchronize the Hermes harness from marigold to CT113/hyacinth.
Secrets/auth/config under the Hermes harness are intentionally copied from
marigold to the CT, but are never committed to this repo.
EOF
}

log() { printf '[hyacinth-sync] %s\n' "$*"; }
fail() { printf '[hyacinth-sync] ERROR: %s\n' "$*" >&2; exit 1; }

while (($#)); do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    -h|--help) usage; exit 0 ;;
    *) fail "unknown argument: $1" ;;
  esac
  shift
done

[[ -d "$SOURCE_DIR" ]] || fail "source dir not found: $SOURCE_DIR"
[[ -f "$SOURCE_DIR/config.yaml" ]] || fail "missing source config.yaml"
[[ -f "$SOURCE_DIR/auth.json" ]] || fail "missing source auth.json"
[[ -f "$EXCLUDE_FILE" ]] || fail "missing exclude file: $EXCLUDE_FILE"
command -v rsync >/dev/null || fail "rsync is required on marigold"
command -v tar >/dev/null || fail "tar is required on marigold"

TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT
STAGE_DIR="$TMP_DIR/hermes"
mkdir -p "$STAGE_DIR"

log "staging Hermes harness from $SOURCE_DIR"
rsync -a --delete --exclude-from "$EXCLUDE_FILE" "$SOURCE_DIR/" "$STAGE_DIR/"

if [[ "$DRY_RUN" -eq 1 ]]; then
  log "dry-run: staged files that would sync to $DEST_DIR"
  find "$STAGE_DIR" -maxdepth 3 -print | sed "s#$STAGE_DIR#$DEST_DIR#" | sort | head -200
  log "dry-run complete; CT was not modified"
  exit 0
fi

log "checking CT $CTID is running"
ssh "$PROXMOX_NODE" "pct status '$CTID' | grep -q 'status: running'"

log "deploying staged harness to $DEST_DIR"
tar -C "$STAGE_DIR" -czf - . | ssh "$PROXMOX_NODE" \
  "pct exec $CTID -- sh -lc 'set -e; mkdir -p \"$DEST_DIR\"; tar -xzf - -C \"$DEST_DIR\" 2>/dev/null; rm -rf \"$DEST_DIR/hermes-agent/.git\"; rm -f \"$DEST_DIR/.update_check\" \"/root/.hermes/.update_check\"; chmod 700 \"$DEST_DIR\"; chmod 600 \"$DEST_DIR/auth.json\" \"$DEST_DIR/config.yaml\" \"$DEST_DIR/.env\" 2>/dev/null || true'"

log "OK"
