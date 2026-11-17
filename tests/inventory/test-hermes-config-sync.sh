#!/usr/bin/env bash
# Scenario tests for hosts/hyacinth/services/hermes-config/hermes-config-sync.sh (needs git + flock).
set -euo pipefail
SYNC="$(cd "$(dirname "$0")/../.." && pwd)/hosts/hyacinth/services/hermes-config/hermes-config-sync.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export HERMES_CONFIG_SYNC_LOCK="$T/lock"
git init -q --bare -b main "$T/remote.git"
git clone -q "$T/remote.git" "$T/seed" 2>/dev/null
mkdir -p "$T/seed/skills/a"; echo v1 > "$T/seed/skills/a/SKILL.md"; echo soul > "$T/seed/SOUL.md"
printf '/skills/*\n!/skills/a/\n' > "$T/seed/.gitignore"
git -C "$T/seed" add -A; git -C "$T/seed" commit -q -m init; git -C "$T/seed" push -q origin main
git clone -q "$T/remote.git" "$T/hy"
run() { HERMES_CONFIG_DIR="$T/hy" bash "$SYNC" >"$T/out" 2>&1; }
ok() { echo "ok - $1"; }; ko() { echo "FAIL - $1"; cat "$T/out"; exit 1; }
remote_has() { git --git-dir="$T/remote.git" show main:"$1" 2>/dev/null; }

run && grep -q "up to date" "$T/out" && ok "nothing to do" || ko "nothing to do"
echo v2 > "$T/hy/skills/a/SKILL.md"; mkdir -p "$T/hy/skills/bundled"; echo x > "$T/hy/skills/bundled/SKILL.md"
run && [[ "$(remote_has skills/a/SKILL.md)" == v2 ]] && ! remote_has skills/bundled/SKILL.md >/dev/null && ok "skill edit pushed, ignored skill not" || ko "skill edit pushed"
git -C "$T/seed" pull -q; echo soul2 > "$T/seed/SOUL.md"; git -C "$T/seed" commit -qam remote; git -C "$T/seed" push -q
run && [[ "$(cat "$T/hy/SOUL.md")" == soul2 ]] && ok "fast-forward from Gitea" || ko "fast-forward"
echo local > "$T/hy/SOUL.md"; run && grep -q "up to date" "$T/out" && [[ "$(remote_has SOUL.md)" == soul2 ]] && ok "edit outside skills/ never committed" || ko "outside skills"
git -C "$T/seed" pull -q; echo soul3 > "$T/seed/SOUL.md"; git -C "$T/seed" commit -qam r3; git -C "$T/seed" push -q
! run && grep -q "block fast-forward" "$T/out" && [[ "$(cat "$T/hy/SOUL.md")" == local ]] && ok "dirty checkout not overwritten" || ko "dirty checkout"
git -C "$T/hy" checkout -q SOUL.md; run >/dev/null; echo v3 > "$T/hy/skills/a/SKILL.md"; git -C "$T/hy" commit -qam localskill
echo v9 > "$T/seed/skills/a/SKILL.md"; git -C "$T/seed" pull -q; git -C "$T/seed" commit -qam conflict; git -C "$T/seed" push -q
before="$(git -C "$T/hy" rev-parse HEAD)"
! run && grep -q "diverged" "$T/out" && [[ "$(git -C "$T/hy" rev-parse HEAD)" == "$before" ]] && ok "divergence fails without rewriting" || ko "divergence"
git -C "$T/hy" switch -q -c other; ! run && grep -q "not on main" "$T/out" && ok "refuses non-main branch" || ko "non-main"
echo "all hermes-config-sync tests passed"
