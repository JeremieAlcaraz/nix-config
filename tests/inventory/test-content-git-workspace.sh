#!/usr/bin/env bash
# shellcheck disable=SC2016 # Assertions intentionally match literal remote-shell variables.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/hosts/bluebell/services/content/git-workspace.sh"
ORCHESTRATOR="$ROOT/hosts/bluebell/scripts/content-workspace.sh"
MARKER="$ROOT/hosts/bluebell/services/content/.CONTENT_GIT_WORKSPACE"
fail() { echo "content Git workspace test failed: $*" >&2; exit 1; }

[[ -x "$SCRIPT" ]] || fail "workspace controller is missing or not executable"
[[ -x "$ORCHESTRATOR" ]] || fail "workspace orchestrator is missing or not executable"
[[ -r "$MARKER" ]] || fail "workspace marker is missing"
bash -n "$SCRIPT"
bash -n "$ORCHESTRATOR"
grep -Fq 'chmod 0644 \"\$stage/content.bundle\"' "$ORCHESTRATOR" || fail "remote bundle is not readable by the unprivileged clone user"

fake="$(mktemp -d)"
trap 'rm -rf "$fake"' EXIT
source_repo="$fake/source"
data_root="$fake/data"
bundle="$fake/content.bundle"
owner="$(id -un)"
group="$(id -gn)"
remote='https://gitea.example.test/owner/content.git'

mkdir -p "$source_repo/content/posts"
git -C "$source_repo" init -q -b main
git -C "$source_repo" config user.name 'Content Workspace Test'
git -C "$source_repo" config user.email content-workspace@example.invalid
printf '# tracked content\n' >"$source_repo/content/posts/test.md"
printf '# code metadata\n' >"$source_repo/README.md"
git -C "$source_repo" add content README.md
git -C "$source_repo" commit -qm 'test: seed workspace'
git -C "$source_repo" bundle create "$bundle" refs/heads/main
git bundle verify "$bundle" >/dev/null

workspace_env=(
  CONTENT_DATA_ROOT="$data_root"
  CONTENT_WORKSPACE_OWNER="$owner"
  CONTENT_WORKSPACE_GROUP="$group"
  CONTENT_GIT_REMOTE_URL="$remote"
  CONTENT_WORKSPACE_MARKER_SOURCE="$MARKER"
)
env "${workspace_env[@]}" "$SCRIPT" init "$bundle" >/dev/null
env "${workspace_env[@]}" "$SCRIPT" check >/dev/null
env "${workspace_env[@]}" "$SCRIPT" init "$bundle" >/dev/null

workspace="$data_root/repo"
[[ "$(git -C "$workspace" remote get-url origin)" == "$remote" ]] || fail "credential-free remote drift"
[[ ! -e "$workspace/content/.git" ]] || fail "nested content repository created"
[[ -z "$(git -C "$workspace" status --porcelain)" ]] || fail "new workspace is dirty"

printf '# allowed\n' >"$workspace/content/posts/allowed.md"
git -C "$workspace" add content/posts/allowed.md
env "${workspace_env[@]}" "$SCRIPT" validate-staged-boundary >/dev/null
git -C "$workspace" reset -q --hard HEAD

printf 'must never be staged by Content\n' >"$workspace/outside.txt"
git -C "$workspace" add outside.txt
if env "${workspace_env[@]}" "$SCRIPT" validate-staged-boundary >/dev/null 2>&1; then
  fail "outside-workspace staged path was accepted"
fi
git -C "$workspace" reset -q --hard HEAD
rm -f "$workspace/outside.txt"

# Exercise the Marigold orchestrator with a local fake Tailscale SSH transport.
# Dirty and untracked source files must not enter the committed-object bundle.
printf 'dirty local edit\n' >>"$source_repo/content/posts/test.md"
printf 'untracked local draft\n' >"$source_repo/content/posts/untracked.md"
mkdir -p "$fake/bin"
cat >"$fake/bin/tailscale" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1" == ssh && "$2" == root@bluebell ]]
shift 2
cd /tmp
exec /bin/bash -c "$1"
EOF
chmod 0755 "$fake/bin/tailscale"
remote_data="$fake/orchestrated-data"
PATH="$fake/bin:$PATH" \
CONTENT_SOURCE_REPO="$source_repo" \
CONTENT_REMOTE_DATA_ROOT="$remote_data" \
CONTENT_REMOTE_OWNER="$owner" \
CONTENT_REMOTE_GROUP="$group" \
  "$ORCHESTRATOR" apply >/dev/null
[[ "$(cat "$remote_data/repo/content/posts/test.md")" == '# tracked content' ]] || fail "dirty local edit entered bundle"
[[ ! -e "$remote_data/repo/content/posts/untracked.md" ]] || fail "untracked local file entered bundle"
[[ -z "$(git -C "$remote_data/repo" status --porcelain)" ]] || fail "orchestrated workspace is dirty"

printf 'content Git workspace tests: bundle bootstrap, committed-only transfer, idempotence, monorepo boundary and staged-path confinement passed\n'
