#!/usr/bin/env bash
# Scenario tests for hosts/hyacinth/services/hermes-config/hermes-config-sync.sh (needs git + flock).
set -euo pipefail
SYNC="$(cd "$(dirname "$0")/../.." && pwd)/hosts/hyacinth/services/hermes-config/hermes-config-sync.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export HERMES_CONFIG_SYNC_LOCK="$T/lock"
export HERMES_CONFIG_SKILLS_HELPER="$(dirname "$SYNC")/hermes-config-skills.py"
git init -q --bare -b main "$T/remote.git"
git clone -q "$T/remote.git" "$T/seed" 2>/dev/null
mkdir -p "$T/seed/skills/a"; echo v1 > "$T/seed/skills/a/SKILL.md"; echo soul > "$T/seed/SOUL.md"
printf '/skills/*\n!/skills/a/\n' > "$T/seed/.gitignore"
git -C "$T/seed" add -A; git -C "$T/seed" commit -q -m init; git -C "$T/seed" push -q origin main
git clone -q "$T/remote.git" "$T/hy"
echo 'bundled:0123' > "$T/hy/skills/.bundled_manifest"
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

# --- infra#904: skills created on Hyacinth are allowlisted and versioned automatically ---
R="$T/r2"; mkdir -p "$R"
git init -q --bare -b main "$R/remote.git"
git clone -q "$R/remote.git" "$R/seed" 2>/dev/null
mkdir -p "$R/seed/skills/productivity/old" "$R/seed/skills/github/repo-mgmt/references"
printf -- '---\nname: old\ndescription: manual skill\n---\nv1\n' > "$R/seed/skills/productivity/old/SKILL.md"
echo v1 > "$R/seed/skills/github/repo-mgmt/SKILL.md"
cat > "$R/seed/.gitignore" <<'EOF'
/*
!/.gitignore
!/SOUL.md
!/skills/
/skills/*
!/skills/.versioned-skills
!/skills/github/
/skills/github/*
!/skills/github/repo-mgmt/
/skills/github/repo-mgmt/*
!/skills/github/repo-mgmt/SKILL.md
!/skills/productivity/
/skills/productivity/*
!/skills/productivity/old/

# Noise inside versioned skills
__pycache__/
EOF
printf '# Liste actuelle :\n# - productivity/old : manual skill.\n' > "$R/seed/skills/.versioned-skills"
echo soul > "$R/seed/SOUL.md"
git -C "$R/seed" add -A; git -C "$R/seed" commit -q -m init; git -C "$R/seed" push -q origin main
git clone -q "$R/remote.git" "$R/hy"
H="$R/hy/skills"
printf 'bun:aa\n' > "$H/.bundled_manifest"
mkdir -p "$H/.hub"; echo '{"version":1,"installed":{"hubby":{"name":"hubby"}}}' > "$H/.hub/lock.json"
mkdir -p "$H/github/repo-mgmt/references"; echo cheat > "$H/github/repo-mgmt/references/c.md"
run2() { HERMES_CONFIG_DIR="$R/hy" bash "$SYNC" >"$T/out" 2>&1; }
remote2() { git --git-dir="$R/remote.git" show main:"$1" 2>/dev/null; }
commits2() { git --git-dir="$R/remote.git" rev-list --count main; }

run2 && grep -q "up to date" "$T/out" && [[ "$(commits2)" == 1 ]] && ok "904: nothing local, no commit" || ko "904: nothing local"

mkdir -p "$H/operations/foo/references" "$H/rootskill" "$H/productivity/new" "$H/note-taking/bun" "$H/hubby"
printf -- '---\nname: foo\ndescription: "Audit hosts."\n---\nbody\n' > "$H/operations/foo/SKILL.md"; echo ref > "$H/operations/foo/references/r.md"
printf -- '---\nname: rootskill\n---\n' > "$H/rootskill/SKILL.md"
printf -- '---\nname: new\ndescription: New productivity skill\n---\n' > "$H/productivity/new/SKILL.md"
printf -- '---\nname: bun\n---\nshipped, edited\n' > "$H/note-taking/bun/SKILL.md"
printf -- '---\nname: hubby\n---\n' > "$H/hubby/SKILL.md"
run2 && remote2 skills/operations/foo/SKILL.md >/dev/null && remote2 skills/operations/foo/references/r.md >/dev/null \
  && ok "904: new skill in a new category pushed with its references" || ko "904: new category skill"
remote2 skills/rootskill/SKILL.md >/dev/null && remote2 skills/productivity/new/SKILL.md >/dev/null \
  && ok "904: root-level and existing-category skills pushed" || ko "904: root/category skills"
! remote2 skills/note-taking/bun/SKILL.md >/dev/null && ! remote2 skills/hubby/SKILL.md >/dev/null \
  && ok "904: bundled and hub skills stay out of Git" || ko "904: bundled/hub excluded"
! remote2 skills/github/repo-mgmt/references/c.md >/dev/null \
  && ! remote2 .gitignore | sed -n '/BEGIN local skills/,/END local skills/p' | grep -q 'repo-mgmt' \
  && ok "904: hand-written SKILL.md-only rule is kept" || ko "904: manual rule kept"
remote2 .gitignore | sed -n '/BEGIN local skills/,/END local skills/p' | grep -qx '/skills/productivity/\*' \
  && ko "904: manual category re-ignored" || ok "904: manual category not re-ignored"
remote2 skills/.versioned-skills | grep -q '^# - operations/foo : Audit hosts.$' && ! remote2 skills/.versioned-skills | grep -q 'productivity/old.*productivity/old' \
  && ok "904: .versioned-skills lists the new skill" || ko "904: versioned-skills"
printf -- '---\nname: old\ndescription: manual skill\n---\nv2\n' > "$H/productivity/old/SKILL.md"
run2 && remote2 skills/productivity/old/SKILL.md | grep -q v2 && ok "904: manual skill edits still pushed" || ko "904: manual skill edit"

n="$(commits2)"; run2 && grep -q "up to date" "$T/out" && [[ "$(commits2)" == "$n" ]] \
  && ok "904: second run is a no-op" || ko "904: idempotence"

rm -rf "$H/operations/foo"
run2 && ! remote2 skills/operations/foo/SKILL.md >/dev/null && ! remote2 .gitignore | grep -q 'operations/foo' \
  && ! remote2 skills/.versioned-skills | grep -q 'operations/foo' && ok "904: deleted skill removed without error" || ko "904: deletion"

echo '# hand edit' >> "$R/hy/.gitignore"; mkdir -p "$H/late"; printf -- '---\nname: late\n---\n' > "$H/late/SKILL.md"
n="$(commits2)"; run2 && grep -q "hand edits" "$T/out" && ! remote2 .gitignore | grep -q 'hand edit' && ! remote2 skills/late/SKILL.md >/dev/null \
  && ok "904: uncommitted .gitignore edit is never committed" || ko "904: dirty .gitignore"
git -C "$R/hy" checkout -q .gitignore
run2 && remote2 skills/late/SKILL.md >/dev/null && ok "904: allowlisting resumes once .gitignore is clean" || ko "904: resume"

echo "all hermes-config-sync tests passed"
