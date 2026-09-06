#!/usr/bin/env bash
set -euo pipefail

ACTION="${1:-check}"
BUNDLE="${2:-}"
DATA_ROOT="${CONTENT_DATA_ROOT:-/var/lib/content}"
WORKSPACE="$DATA_ROOT/repo"
MARKER="$DATA_ROOT/.CONTENT_GIT_WORKSPACE"
MARKER_SOURCE="${CONTENT_WORKSPACE_MARKER_SOURCE:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/.CONTENT_GIT_WORKSPACE}"
OWNER="${CONTENT_WORKSPACE_OWNER:-contentdev}"
GROUP="${CONTENT_WORKSPACE_GROUP:-contentdev}"
REMOTE_URL="${CONTENT_GIT_REMOTE_URL:-https://host.tailnet.example/jeremiealcaraz/j12zcontent.git}"
STAGE=""
VERIFY_REPO=""

usage() {
  echo "Usage: git-workspace.sh [check|init <bundle>|validate-staged-boundary]" >&2
  exit 2
}

[[ "$DATA_ROOT" == /* && "$DATA_ROOT" != / ]] || {
  echo "content data root must be an absolute non-root path" >&2
  exit 1
}

if [[ "$DATA_ROOT" == /var/lib/content && "$(id -u)" != 0 ]]; then
  echo "root is required for the canonical content workspace" >&2
  exit 1
fi
id "$OWNER" >/dev/null 2>&1 || { echo "missing workspace owner: $OWNER" >&2; exit 1; }
case " $(id -Gn "$OWNER") " in
  *" $GROUP "*) ;;
  *) echo "workspace owner $OWNER is not a member of group $GROUP" >&2; exit 1 ;;
esac

run_as_owner() {
  if [[ "$(id -un)" == "$OWNER" ]]; then
    "$@"
  else
    runuser -u "$OWNER" -- "$@"
  fi
}

stat_owner_group() {
  if stat -c '%U:%G' "$1" >/dev/null 2>&1; then
    stat -c '%U:%G' "$1"
  else
    stat -f '%Su:%Sg' "$1"
  fi
}

stat_owner_group_mode() {
  if stat -c '%U:%G:%a' "$1" >/dev/null 2>&1; then
    stat -c '%U:%G:%a' "$1"
  else
    stat -f '%Su:%Sg:%Lp' "$1"
  fi
}

validate_staged_boundary() {
  [[ -d "$WORKSPACE/.git" ]] || { echo "missing Git workspace: $WORKSPACE" >&2; exit 1; }
  local staged outside
  staged="$(run_as_owner git -C "$WORKSPACE" diff --cached --name-only --diff-filter=ACDMRTUXB)"
  outside="$(printf '%s\n' "$staged" | awk 'NF && $0 !~ /^content\// {print}')"
  if [[ -n "$outside" ]]; then
    printf 'staged path outside content/:\n%s\n' "$outside" >&2
    exit 1
  fi
}

check_workspace() {
  [[ -d "$WORKSPACE/.git" ]] || { echo "missing Git workspace: $WORKSPACE" >&2; exit 1; }
  [[ -d "$WORKSPACE/content" ]] || { echo "missing content directory: $WORKSPACE/content" >&2; exit 1; }
  [[ ! -e "$WORKSPACE/content/.git" ]] || { echo "nested content Git repository is forbidden" >&2; exit 1; }
  [[ -r "$MARKER" ]] || { echo "missing content workspace marker: $MARKER" >&2; exit 1; }
  [[ "$(stat_owner_group_mode "$MARKER")" == "root:$GROUP:444" || "$DATA_ROOT" != /var/lib/content ]] || {
    echo "unsafe canonical content workspace marker" >&2
    exit 1
  }
  [[ "$(stat_owner_group "$WORKSPACE")" == "$OWNER:$GROUP" ]] || {
    echo "unexpected workspace ownership" >&2
    exit 1
  }
  local physical_workspace
  physical_workspace="$(cd "$WORKSPACE" && pwd -P)"
  [[ "$(run_as_owner git -C "$WORKSPACE" rev-parse --show-toplevel)" == "$physical_workspace" ]] || {
    echo "workspace is not its Git toplevel" >&2
    exit 1
  }
  [[ "$(run_as_owner git -C "$WORKSPACE" branch --show-current)" == main ]] || {
    echo "content workspace is not on main" >&2
    exit 1
  }
  [[ "$(run_as_owner git -C "$WORKSPACE" remote get-url origin)" == "$REMOTE_URL" ]] || {
    echo "content workspace remote drift" >&2
    exit 1
  }
  [[ -z "$(run_as_owner git -C "$WORKSPACE" status --porcelain --untracked-files=normal)" ]] || {
    echo "content workspace is not clean" >&2
    exit 1
  }
  run_as_owner git -C "$WORKSPACE" fsck --no-dangling >/dev/null
  [[ -n "$(run_as_owner git -C "$WORKSPACE" ls-files content)" ]] || {
    echo "content directory is not tracked" >&2
    exit 1
  }
  validate_staged_boundary
  printf 'content Git workspace check OK: %s at %s\n' "$WORKSPACE" "$(run_as_owner git -C "$WORKSPACE" rev-parse HEAD)"
}

init_workspace() {
  [[ -n "$BUNDLE" && -f "$BUNDLE" ]] || { echo "a readable Git bundle is required" >&2; exit 1; }
  [[ -r "$MARKER_SOURCE" ]] || { echo "missing workspace marker declaration" >&2; exit 1; }
  cleanup_transients() {
    [[ -z "$STAGE" ]] || rm -rf "$STAGE"
    [[ -z "$VERIFY_REPO" ]] || rm -rf "$VERIFY_REPO"
  }
  trap cleanup_transients EXIT
  VERIFY_REPO="$(mktemp -d)"
  git -C "$VERIFY_REPO" init --bare -q
  git -C "$VERIFY_REPO" bundle verify "$BUNDLE" >/dev/null
  rm -rf "$VERIFY_REPO"
  VERIFY_REPO=""

  install -d -m 0755 -o "$OWNER" -g "$GROUP" "$DATA_ROOT"
  if [[ -e "$WORKSPACE" ]]; then
    check_workspace
    echo "content Git workspace already converged"
    return 0
  fi

  STAGE="$(mktemp -d "$DATA_ROOT/.repo-stage.XXXXXX")"
  chown "$OWNER:$GROUP" "$STAGE"
  run_as_owner git clone --no-hardlinks --branch main "$BUNDLE" "$STAGE/repo" >/dev/null
  run_as_owner git -C "$STAGE/repo" remote set-url origin "$REMOTE_URL"
  [[ -z "$(run_as_owner git -C "$STAGE/repo" status --porcelain)" ]]
  mv "$STAGE/repo" "$WORKSPACE"
  if [[ "$DATA_ROOT" == /var/lib/content ]]; then
    install -m 0444 -o root -g "$GROUP" "$MARKER_SOURCE" "$MARKER"
  else
    install -m 0444 "$MARKER_SOURCE" "$MARKER"
  fi
  trap - EXIT
  rmdir "$STAGE"
  STAGE=""
  check_workspace
  echo "content Git workspace initialized without network credentials"
}

case "$ACTION" in
  check) check_workspace ;;
  init) init_workspace ;;
  validate-staged-boundary) validate_staged_boundary ;;
  *) usage ;;
esac
