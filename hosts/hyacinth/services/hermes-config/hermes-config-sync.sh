#!/usr/bin/env bash
# Keep HERMES_HOME (/root/.hermes), the hermes-config checkout, in step with Gitea main (infra#902, #903).
# 1. Allowlist skills created on Hyacinth (not shipped with Hermes nor from the hub) in the
#    generated blocks of .gitignore and skills/.versioned-skills (infra#904).
# 2. Commit Hermes' own skill edits (allowlisted paths under skills/, plus that .gitignore block) and push to main.
# 3. Fast-forward to changes pushed elsewhere.
# Never rebases, merges, resets or force-pushes: a diverged or dirty checkout fails loudly instead.
set -euo pipefail

REPO="${HERMES_CONFIG_DIR:-/root/.hermes}"
LOCK="${HERMES_CONFIG_SYNC_LOCK:-/run/hermes-config-sync.lock}"
SKILLS_HELPER="${HERMES_CONFIG_SKILLS_HELPER:-$(dirname "$(readlink -f "$0")")/hermes-config-skills.py}"
BRANCH=main

log() { printf '[hermes-config-sync] %s\n' "$*"; }
fail() { printf '[hermes-config-sync] ERROR: %s\n' "$*" >&2; exit 1; }

exec 9>"$LOCK"
flock -n 9 || { log "another sync is running"; exit 0; }
cd "$REPO"
[[ "$(git branch --show-current)" == "$BRANCH" ]] || fail "checkout is not on $BRANCH; refusing"
git diff --cached --quiet || fail "index already has staged changes; refusing"

if git diff --quiet -- .gitignore; then
  python3 "$SKILLS_HELPER" "$REPO" | while IFS= read -r line; do log "$line"; done
  git add -- .gitignore
else
  log "WARNING: .gitignore has uncommitted hand edits; skipping local skill allowlisting"
fi

git add -A -- skills
if ! git diff --cached --quiet; then
  outside="$(git diff --cached --name-only | grep -vE '^(skills/|\.gitignore$)' || true)"
  [[ -z "$outside" ]] || { git reset -q; fail "staged files outside skills/; refusing"; }
  files="$(git diff --cached --name-only | head -20)"
  git commit -q -m "skills: save Hermes skill changes" -m "$files"
  log "committed $(git diff --name-only HEAD~1 HEAD | wc -l) skill file(s)"
fi

git fetch -q origin "$BRANCH"
local_head="$(git rev-parse HEAD)" remote_head="$(git rev-parse "origin/$BRANCH")"
if [[ "$local_head" == "$remote_head" ]]; then
  log "up to date"
elif git merge-base --is-ancestor "$remote_head" "$local_head"; then
  git push -q origin "HEAD:refs/heads/$BRANCH"
  log "pushed ${local_head:0:7}"
elif git merge-base --is-ancestor "$local_head" "$remote_head"; then
  git diff --quiet || fail "local edits outside skills/ block fast-forward; resolve by hand"
  git merge -q --ff-only "origin/$BRANCH"
  log "fast-forwarded to ${remote_head:0:7}"
else
  fail "local and Gitea histories diverged; resolve by hand (nothing was overwritten)"
fi
