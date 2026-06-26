#!/usr/bin/env bash
set -euo pipefail

export COPYFILE_DISABLE=1

CTID="${HYACINTH_CTID:-113}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
AGENTS_SOURCE_DIR="${HYACINTH_AGENTS_SOURCE:-~/code/agents}"
AGENTS_DEST_DIR="${HYACINTH_AGENTS_DIR:-/root/c/agents}"
RUNTIME_DIR="${HYACINTH_RUNTIME_DIR:-/root/.local/state/hermes-runtime}"
REMOTE_URL="${HYACINTH_AGENTS_REMOTE:-}"

log() { printf '[hyacinth-agents-checkout] %s\n' "$*"; }
fail() { printf '[hyacinth-agents-checkout] ERROR: %s\n' "$*" >&2; exit 1; }

[[ -d "$AGENTS_SOURCE_DIR/.git" ]] || fail "agents source is not a Git checkout: $AGENTS_SOURCE_DIR"
command -v git >/dev/null || fail "git is required on marigold"
command -v tar >/dev/null || fail "tar is required on marigold"

if [[ -z "$REMOTE_URL" ]]; then
  REMOTE_URL="$(git -C "$AGENTS_SOURCE_DIR" remote get-url origin)"
fi

TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT
STAGE_DIR="$TMP_DIR/agents"

log "creating clean agents checkout from $AGENTS_SOURCE_DIR"
git clone --quiet --no-local "$AGENTS_SOURCE_DIR" "$STAGE_DIR"
git -C "$STAGE_DIR" remote set-url origin "$REMOTE_URL"

git -C "$STAGE_DIR" status --porcelain=v1 --untracked-files=no | grep -q . && fail "staged checkout is dirty"
test -f "$STAGE_DIR/harness/hermes-runtime/skills/plannotator-telegram/SKILL.md" || fail "staged checkout missing plannotator-telegram skill"
test -f "$STAGE_DIR/harness/hermes-runtime/skills/software-development/test-driven-development/SKILL.md" || fail "staged checkout missing CT-preserved TDD skill"

log "checking CT $CTID is running"
ssh "$PROXMOX_NODE" "pct status '$CTID' | grep -q 'status: running'"

ARCHIVE="$TMP_DIR/agents.tar.gz"
tar -C "$STAGE_DIR" -czf "$ARCHIVE" .

log "installing checkout at $AGENTS_DEST_DIR"
cat "$ARCHIVE" | ssh "$PROXMOX_NODE" "pct exec $CTID -- bash -lc $(printf '%q' "set -euo pipefail
agents='$AGENTS_DEST_DIR'
runtime='$RUNTIME_DIR'
stamp=\$(date -u +%Y%m%dT%H%M%SZ)
backup=''
if [ -d \"\$agents/.git\" ]; then
  chown -R root:root \"\$agents\"
  if [ -n \"\$(git -C \"\$agents\" status --porcelain=v1 2>/dev/null)\" ]; then
    echo \"existing agents checkout is dirty; refusing to overwrite\" >&2
    git -C \"\$agents\" status --short >&2 || true
    exit 3
  fi
  backup=\"\${agents}.clean-checkout-\${stamp}\"
  mv \"\$agents\" \"\$backup\"
elif [ -e \"\$agents\" ]; then
  test -f \"\$runtime/config.yaml\"
  backup=\"\${agents}.pre-git-\${stamp}\"
  mv \"\$agents\" \"\$backup\"
fi

mkdir -p \"\$agents\"
tar -xzf - -C \"\$agents\" 2>/dev/null
chown -R root:root \"\$agents\"
if [ -n \"\$backup\" ]; then
  echo \"previous agents tree preserved temporarily at \$backup\"
fi

cd \"\$agents\"
git remote set-url origin '$REMOTE_URL'
test -f harness/hermes-runtime/skills/plannotator-telegram/SKILL.md
test -f harness/hermes-runtime/skills/software-development/test-driven-development/SKILL.md
mkdir -p \"\$runtime\"
if [ -e \"\$runtime/skills\" ] && [ ! -L \"\$runtime/skills\" ]; then
  mv \"\$runtime/skills\" \"\$runtime/skills.pre-git-\$stamp\"
fi
ln -sfn \"\$agents/harness/hermes-runtime/skills\" \"\$runtime/skills\"
if [ -n \"\$backup\" ] && [ '${HYACINTH_KEEP_AGENTS_BACKUP:-0}' != '1' ]; then
  rm -rf \"\$backup\"
fi
")"

log "OK"
