#!/usr/bin/env bash
set -euo pipefail

export COPYFILE_DISABLE=1

CTID="${HYACINTH_CTID:-113}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
AGENTS_SOURCE_DIR="${HYACINTH_AGENTS_SOURCE:-~/code/agents}"
AGENTS_DEST_DIR="${HYACINTH_AGENTS_DIR:-/root/c/agents}"
RUNTIME_DIR="${HYACINTH_RUNTIME_DIR:-/root/.local/state/hermes-runtime}"
REMOTE_URL="${HYACINTH_AGENTS_REMOTE:-}"
EXPECTED_BRANCH="${HYACINTH_AGENTS_EXPECTED_BRANCH:-main}"
ALLOW_REPLACE_BRANCH="${HYACINTH_REPLACE_AGENTS_BRANCH:-0}"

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
  if [ '$ALLOW_REPLACE_BRANCH' != '1' ]; then
    current_branch=\"\$(git -C \"\$agents\" branch --show-current 2>/dev/null || true)\"
    current_head=\"\$(git -C \"\$agents\" rev-parse HEAD 2>/dev/null || true)\"
    expected_ref=\"refs/remotes/origin/$EXPECTED_BRANCH\"
    expected_head=\"\$(git -C \"\$agents\" rev-parse \"\$expected_ref\" 2>/dev/null || true)\"
    if [ \"\$current_branch\" != '$EXPECTED_BRANCH' ]; then
      echo \"existing agents checkout is on branch '\${current_branch:-detached}', not '$EXPECTED_BRANCH'; refusing to overwrite\" >&2
      echo \"This may be a live unmerged Hermes skill review branch.\" >&2
      echo \"Merge/revert/switch intentionally before hyacinth-apply, or set HYACINTH_REPLACE_AGENTS_BRANCH=1 to replace it.\" >&2
      exit 4
    fi
    if [ -n \"\$expected_head\" ] && [ \"\$current_head\" != \"\$expected_head\" ]; then
      if ! git -C \"\$agents\" merge-base --is-ancestor \"\$current_head\" \"\$expected_head\" 2>/dev/null; then
        echo \"existing agents checkout HEAD is not an ancestor of \$expected_ref; refusing to overwrite\" >&2
        echo \"current HEAD:  \$current_head\" >&2
        echo \"expected HEAD: \$expected_head\" >&2
        echo \"This may be a local commit or live unmerged Hermes skill update.\" >&2
        echo \"Merge/revert/sync intentionally before hyacinth-apply, or set HYACINTH_REPLACE_AGENTS_BRANCH=1 to replace it.\" >&2
        exit 4
      fi
    fi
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
