#!/usr/bin/env bash
set -euo pipefail

export COPYFILE_DISABLE=1

CTID="${HYACINTH_CTID:-113}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
RUNTIME_SOURCE_DIR="${HYACINTH_SOURCE_DIR:-~/code/agents/harness/hermes-runtime}"
RUNTIME_DEST_DIR="${HYACINTH_DEST_DIR:-/root/c/agents/harness/hermes-runtime}"
AGENT_SOURCE_DIR="${HYACINTH_AGENT_SOURCE:-~/code/hermes-agent}"
AGENT_DEST_DIR="${HYACINTH_AGENT_DIR:-/root/c/hermes-agent}"
EXCLUDE_FILE="${HYACINTH_EXCLUDE_FILE:-hosts/hyacinth/hermes-runtime.exclude}"
DRY_RUN=0

usage() {
  cat <<'EOF'
Usage: hosts/hyacinth/scripts/sync-runtime.sh [--dry-run]

Synchronize Hermes runtime/config/secrets and source from marigold to CT113/hyacinth.

Defaults:
  runtime source: ~/code/agents/harness/hermes-runtime
  runtime dest:   /root/c/agents/harness/hermes-runtime
  source checkout:~/code/hermes-agent
  source dest:    /root/c/hermes-agent

Secrets/auth/config under the Hermes runtime are intentionally copied from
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

[[ -d "$RUNTIME_SOURCE_DIR" ]] || fail "runtime source dir not found: $RUNTIME_SOURCE_DIR"
[[ -f "$RUNTIME_SOURCE_DIR/config.yaml" ]] || fail "missing runtime config.yaml"
[[ -f "$RUNTIME_SOURCE_DIR/auth.json" ]] || fail "missing runtime auth.json"
[[ -d "$AGENT_SOURCE_DIR" ]] || fail "Hermes source dir not found: $AGENT_SOURCE_DIR"
[[ -f "$AGENT_SOURCE_DIR/pyproject.toml" ]] || fail "missing Hermes pyproject.toml in: $AGENT_SOURCE_DIR"
[[ -f "$EXCLUDE_FILE" ]] || fail "missing exclude file: $EXCLUDE_FILE"
command -v rsync >/dev/null || fail "rsync is required on marigold"
command -v tar >/dev/null || fail "tar is required on marigold"

TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT
RUNTIME_STAGE_DIR="$TMP_DIR/hermes-runtime"
AGENT_STAGE_DIR="$TMP_DIR/hermes-agent"
mkdir -p "$RUNTIME_STAGE_DIR" "$AGENT_STAGE_DIR"

log "staging Hermes runtime from $RUNTIME_SOURCE_DIR"
rsync -a --delete --exclude-from "$EXCLUDE_FILE" "$RUNTIME_SOURCE_DIR/" "$RUNTIME_STAGE_DIR/"
rm -f "$RUNTIME_STAGE_DIR/hermes-agent"

log "staging Hermes source from $AGENT_SOURCE_DIR"
rsync -a --delete \
  --exclude '.git/' \
  --exclude '.git/**' \
  --exclude 'venv/' \
  --exclude 'venv/**' \
  --exclude 'node_modules/' \
  --exclude 'node_modules/**' \
  --exclude '__pycache__/' \
  --exclude '__pycache__/**' \
  --exclude '*.pyc' \
  --exclude '.DS_Store' \
  "$AGENT_SOURCE_DIR/" "$AGENT_STAGE_DIR/"

if [[ "$DRY_RUN" -eq 1 ]]; then
  log "dry-run: staged runtime files that would sync to $RUNTIME_DEST_DIR"
  find "$RUNTIME_STAGE_DIR" -maxdepth 3 -print | sed "s#$RUNTIME_STAGE_DIR#$RUNTIME_DEST_DIR#" | sort | head -200
  log "dry-run: staged source files that would sync to $AGENT_DEST_DIR"
  find "$AGENT_STAGE_DIR" -maxdepth 2 -print | sed "s#$AGENT_STAGE_DIR#$AGENT_DEST_DIR#" | sort | head -200
  log "dry-run complete; CT was not modified"
  exit 0
fi

log "checking CT $CTID is running"
ssh "$PROXMOX_NODE" "pct status '$CTID' | grep -q 'status: running'"

log "deploying staged runtime to $RUNTIME_DEST_DIR"
tar -C "$RUNTIME_STAGE_DIR" -czf - . | ssh "$PROXMOX_NODE" \
  "pct exec $CTID -- sh -lc 'set -e; mkdir -p \"$RUNTIME_DEST_DIR\"; tar -xzf - -C \"$RUNTIME_DEST_DIR\" 2>/dev/null; rm -f \"$RUNTIME_DEST_DIR/hermes-agent\"; rm -f \"$RUNTIME_DEST_DIR/.update_check\" \"/root/.hermes/.update_check\"; chmod 700 \"$RUNTIME_DEST_DIR\"; chmod 600 \"$RUNTIME_DEST_DIR/auth.json\" \"$RUNTIME_DEST_DIR/config.yaml\" \"$RUNTIME_DEST_DIR/.env\" 2>/dev/null || true'"

log "deploying staged source to $AGENT_DEST_DIR"
tar -C "$AGENT_STAGE_DIR" -czf - . | ssh "$PROXMOX_NODE" \
  "pct exec $CTID -- sh -lc 'set -e; mkdir -p \"$AGENT_DEST_DIR\"; tar -xzf - -C \"$AGENT_DEST_DIR\" 2>/dev/null; rm -rf \"$AGENT_DEST_DIR/.git\"; chmod 755 \"$AGENT_DEST_DIR\"'"

log "installing old-path compatibility symlink"
ssh "$PROXMOX_NODE" "pct exec $CTID -- sh -lc 'set -e; mkdir -p /root/c/agents/harness; if [ ! -e /root/c/agents/harness/hermes ]; then ln -s hermes-runtime /root/c/agents/harness/hermes; fi'"

log "OK"
