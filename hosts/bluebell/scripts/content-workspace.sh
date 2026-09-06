#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
case "$MODE" in
  dry-run|check|apply) ;;
  *) echo "Usage: content-workspace.sh [dry-run|check|apply]" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICE="$ROOT/hosts/bluebell/services/content"
SOURCE_REPO="${CONTENT_SOURCE_REPO:-$HOME/c/j12zcontent}"
REMOTE_URL="https://host.tailnet.example/jeremiealcaraz/j12zcontent.git"
REMOTE_DATA_ROOT="${CONTENT_REMOTE_DATA_ROOT:-/var/lib/content}"
REMOTE_OWNER="${CONTENT_REMOTE_OWNER:-contentdev}"
REMOTE_GROUP="${CONTENT_REMOTE_GROUP:-contentdev}"

for file in git-workspace.sh .CONTENT_GIT_WORKSPACE; do
  [[ -f "$SERVICE/$file" ]] || { echo "missing content workspace declaration: $file" >&2; exit 1; }
done

cat <<EOF
Bluebell durable Content Git workspace plan
  mode:          $MODE
  source ref:    $SOURCE_REPO refs/heads/main
  target:        root@bluebell:$REMOTE_DATA_ROOT/repo
  remote URL:    $REMOTE_URL (credential-free declaration)
  runtime owner: contentdev:contentdev
  Mutagen root:  /srv/j12zcontent/repo (code only)
EOF

if [[ "$MODE" == dry-run ]]; then
  cat <<'EOF'
DRY RUN: no bundle, SSH connection, Git workspace, service, Mutagen or remote mutation was performed.
The apply mode transfers only committed objects reachable from local main. Dirty or untracked local files are never included.
EOF
  exit 0
fi

command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 1; }

payload="$(mktemp -d)"
archive="$(mktemp)"
cleanup() { rm -rf "$payload"; rm -f "$archive"; }
trap cleanup EXIT
install -m 0755 "$SERVICE/git-workspace.sh" "$payload/git-workspace.sh"
install -m 0444 "$SERVICE/.CONTENT_GIT_WORKSPACE" "$payload/.CONTENT_GIT_WORKSPACE"

remote_action="$MODE"
if [[ "$MODE" == apply ]]; then
  [[ -d "$SOURCE_REPO/.git" ]] || { echo "missing source Git repository: $SOURCE_REPO" >&2; exit 1; }
  source_physical="$(cd "$SOURCE_REPO" && pwd -P)"
  [[ "$(git -C "$SOURCE_REPO" rev-parse --show-toplevel)" == "$source_physical" ]] || {
    echo "source path is not the Git toplevel" >&2
    exit 1
  }
  git -C "$SOURCE_REPO" show-ref --verify --quiet refs/heads/main || { echo "missing local main branch" >&2; exit 1; }
  git -C "$SOURCE_REPO" bundle create "$payload/content.bundle" refs/heads/main
  git bundle verify "$payload/content.bundle" >/dev/null
  remote_action=init
fi
tar -C "$payload" -cf "$archive" .

# The quoted variables intentionally expand in the remote shell.
# shellcheck disable=SC2016
tailscale ssh root@bluebell \
  "set -euo pipefail; stage=\$(mktemp -d); trap 'rm -rf \"\$stage\"' EXIT; tar -C \"\$stage\" -xf -; chmod 0755 \"\$stage\"; test ! -e \"\$stage/content.bundle\" || chmod 0644 \"\$stage/content.bundle\"; CONTENT_DATA_ROOT='$REMOTE_DATA_ROOT' CONTENT_WORKSPACE_OWNER='$REMOTE_OWNER' CONTENT_WORKSPACE_GROUP='$REMOTE_GROUP' CONTENT_GIT_REMOTE_URL='$REMOTE_URL' CONTENT_WORKSPACE_MARKER_SOURCE=\"\$stage/.CONTENT_GIT_WORKSPACE\" \"\$stage/git-workspace.sh\" '$remote_action' \"\$stage/content.bundle\"" \
  <"$archive"
