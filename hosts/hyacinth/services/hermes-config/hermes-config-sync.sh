#!/usr/bin/env bash
# Keep HERMES_HOME (/root/.hermes), the hermes-config checkout, in step with Gitea main (infra#902, #903).
# 1. Allowlist skills created on Hyacinth (not shipped with Hermes nor from the hub) in the
#    generated blocks of .gitignore and skills/.versioned-skills (infra#904).
# 2. Export cron job definitions to cron-definitions.json and keep plugins/hooks that are their
#    own Git checkouts out of the parent repository (infra#917).
# 3. Commit Hermes' own edits under the allowlisted paths (skills/, plugins/, hooks/, scripts/,
#    config.yaml, cron-definitions.json, the generated .gitignore block), after a secret guard,
#    and push to main.
# 4. Fast-forward to changes pushed elsewhere.
# Never rebases, merges, resets or force-pushes: a diverged or dirty checkout fails loudly instead.
set -euo pipefail

REPO="${HERMES_CONFIG_DIR:-/root/.hermes}"
LOCK="${HERMES_CONFIG_SYNC_LOCK:-/run/hermes-config-sync.lock}"
SKILLS_HELPER="${HERMES_CONFIG_SKILLS_HELPER:-$(dirname "$(readlink -f "$0")")/hermes-config-skills.py}"
STATE_HELPER="${HERMES_CONFIG_STATE_HELPER:-$(dirname "$(readlink -f "$0")")/hermes-config-state.py}"
# Paths committed automatically; each must also be allowed by the repository .gitignore.
SAVED_PATHS=(skills plugins hooks scripts config.yaml cron-definitions.json)
SAVED_RE='^(skills/|plugins/|hooks/|scripts/|config\.yaml$|cron-definitions\.json$|\.gitignore$)'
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

python3 "$STATE_HELPER" prepare "$REPO" | while IFS= read -r line; do log "$line"; done

# Stage only the saved paths that exist or are tracked and that .gitignore allows
# (an explicit ignored path would make git add fail).
paths=()
for p in "${SAVED_PATHS[@]}"; do
  if [[ -e "$p" ]] && ! git check-ignore -q -- "$p"; then
    paths+=("$p")
  elif [[ ! -e "$p" ]] && [[ -n "$(git ls-files -- "$p")" ]]; then
    paths+=("$p")
  fi
done
[[ ${#paths[@]} -eq 0 ]] || git add -A -- "${paths[@]}"
if ! git diff --cached --quiet; then
  outside="$(git diff --cached --name-only | grep -vE "$SAVED_RE" || true)"
  [[ -z "$outside" ]] || { git reset -q; fail "staged files outside the saved paths; refusing"; }
  if ! python3 "$STATE_HELPER" guard "$REPO" >&2; then
    git reset -q
    fail "secret guard refused the staged files; nothing committed"
  fi
  files="$(git diff --cached --name-only | head -20)"
  git commit -q -m "hermes: save Hermes changes" -m "$files"
  log "committed $(git diff --name-only HEAD~1 HEAD | wc -l) file(s)"
fi

git fetch -q origin "$BRANCH"
local_head="$(git rev-parse HEAD)" remote_head="$(git rev-parse "origin/$BRANCH")"
if [[ "$local_head" == "$remote_head" ]]; then
  log "up to date"
elif git merge-base --is-ancestor "$remote_head" "$local_head"; then
  git push -q origin "HEAD:refs/heads/$BRANCH"
  log "pushed ${local_head:0:7}"
elif git merge-base --is-ancestor "$local_head" "$remote_head"; then
  git diff --quiet || fail "local edits outside the saved paths block fast-forward; resolve by hand"
  git merge -q --ff-only "origin/$BRANCH"
  log "fast-forwarded to ${remote_head:0:7}"
else
  fail "local and Gitea histories diverged; resolve by hand (nothing was overwritten)"
fi
