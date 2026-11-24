#!/usr/bin/env bash
# Scenario tests for hosts/hyacinth/services/hermes-config/hermes-config-sync.sh (needs git + flock).
set -euo pipefail
SYNC="$(cd "$(dirname "$0")/../.." && pwd)/hosts/hyacinth/services/hermes-config/hermes-config-sync.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export HERMES_CONFIG_SYNC_LOCK="$T/lock"
export HERMES_CONFIG_SKILLS_HELPER="$(dirname "$SYNC")/hermes-config-skills.py"
export HERMES_CONFIG_STATE_HELPER="$(dirname "$SYNC")/hermes-config-state.py"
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
echo local > "$T/hy/SOUL.md"; run && grep -q "up to date" "$T/out" && [[ "$(remote_has SOUL.md)" == soul2 ]] && ok "edit outside the saved paths never committed" || ko "outside skills"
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

# --- infra#917: plugins, hooks, scripts, config.yaml and cron definitions are versioned ---
V="$T/r3"; mkdir -p "$V"
git init -q --bare -b main "$V/remote.git"
git clone -q "$V/remote.git" "$V/seed" 2>/dev/null
cat > "$V/seed/.gitignore" <<'EOF'
/*
!/.gitignore
!/SOUL.md
!/skills/
!/plugins/
!/hooks/
!/scripts/
!/config.yaml
!/cron-definitions.json
/skills/*

# Noise
__pycache__/
*.pyc
node_modules/
.venv/
*.log
.env
.env.*
EOF
echo soul > "$V/seed/SOUL.md"
git -C "$V/seed" add -A; git -C "$V/seed" commit -q -m init; git -C "$V/seed" push -q origin main
git clone -q "$V/remote.git" "$V/hy"
Y="$V/hy"
run3() { HERMES_CONFIG_DIR="$Y" bash "$SYNC" >"$T/out" 2>&1; }
remote3() { git --git-dir="$V/remote.git" show main:"$1" 2>/dev/null; }
commits3() { git --git-dir="$V/remote.git" rev-list --count main; }
printf 'TELEGRAM_BOT_TOKEN=1234567890:%s\nOPENAI_API_KEY=not-a-real-key-0123456789\nTZ=Europe/Paris\n' "$(printf 'A%.0s' $(seq 35))" > "$Y/.env"
echo '{"providers":{"x":{"access_token":"fake-access-token-abcdefghijklmnop"}}}' > "$Y/auth.json"
mkdir -p "$Y/cron" "$Y/plugins/hello/__pycache__" "$Y/hooks/ping" "$Y/scripts" "$Y/sessions"
cat > "$Y/cron/jobs.json" <<'EOF'
{"jobs":[{"id":"b2","name":"Weekly","prompt":"say hi","schedule":{"kind":"cron","expr":"0 8 * * 3"},"repeat":{"times":null,"completed":3},"enabled":true,"state":"scheduled","next_run_at":"2026-11-25T08:00:00+01:00","last_run_at":"2026-11-18T08:00:00+01:00","last_status":"ok","failure_streak":0,"deliver":"origin","created_at":"2026-11-02T17:11:24Z"},
{"id":"a1","name":"Once","prompt":"call","schedule":{"kind":"once","run_at":"2026-11-27T09:00:00+01:00"},"repeat":{"times":1,"completed":0},"enabled":true,"state":"scheduled","next_run_at":"2026-11-27T09:00:00+01:00","created_at":"2026-11-04T16:38:08Z"}],"updated_at":"2026-11-24T09:00:00Z"}
EOF
printf 'name: hello\nversion: 1\n' > "$Y/plugins/hello/plugin.yaml"; echo 'def register(ctx): pass' > "$Y/plugins/hello/__init__.py"
echo junk > "$Y/plugins/hello/__pycache__/x.pyc"; echo 'SECRET=1' > "$Y/plugins/hello/.env"
printf 'name: ping\nevents: [agent:end]\n' > "$Y/hooks/ping/HOOK.yaml"; echo 'async def handle(e, c): pass' > "$Y/hooks/ping/handler.py"
echo 'echo hi' > "$Y/scripts/hi.sh"; echo 'model: {default: x}' > "$Y/config.yaml"; echo s > "$Y/sessions/s.json"
run3 && remote3 plugins/hello/plugin.yaml >/dev/null && remote3 hooks/ping/HOOK.yaml >/dev/null && remote3 scripts/hi.sh >/dev/null \
  && remote3 config.yaml >/dev/null && ok "917: plugin, hook, script and config.yaml pushed" || ko "917: new paths pushed"
! remote3 plugins/hello/.env >/dev/null && ! remote3 plugins/hello/__pycache__/x.pyc >/dev/null && ! remote3 .env >/dev/null \
  && ! remote3 auth.json >/dev/null && ! remote3 sessions/s.json >/dev/null && ! remote3 cron/jobs.json >/dev/null \
  && ok "917: secrets, caches, sessions and live cron store stay out" || ko "917: excluded paths"
remote3 cron-definitions.json | python3 -c '
import json,sys; d=json.load(sys.stdin); j=d["jobs"]
assert [x["id"] for x in j]==["a1","b2"], j
assert all(k not in x for x in j for k in ("state","next_run_at","last_run_at","last_status","failure_streak","repeat"))
assert j[0]["repeat_times"]==1 and "repeat_times" not in j[1] and j[1]["schedule"]["expr"]=="0 8 * * 3"' \
  && ok "917: cron export keeps definitions only, sorted" || ko "917: cron export"
n="$(commits3)"
python3 - "$Y/cron/jobs.json" <<'PY'
import json,sys; p=sys.argv[1]; d=json.load(open(p)); j=d["jobs"][0]
j.update(last_run_at="2026-11-25T08:00:00+01:00", next_run_at="2026-12-02T08:00:00+01:00", last_status="error", failure_streak=1)
j["repeat"]["completed"]=4; d["updated_at"]="x"; json.dump(d,open(p,"w"))
PY
run3 && [[ "$(commits3)" == "$n" ]] && grep -q "up to date" "$T/out" && ok "917: a cron run creates no commit" || ko "917: cron run noise"
python3 - "$Y/cron/jobs.json" <<'PY'
import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["jobs"][0]["schedule"]["expr"]="0 9 * * 3"; json.dump(d,open(p,"w"))
PY
run3 && remote3 cron-definitions.json | grep -q '0 9 \* \* 3' && ok "917: a schedule change is committed" || ko "917: cron change"
n="$(commits3)"
echo 'token = "sk-abcdefghijklmnopqrstuvwxyz012345"' > "$Y/hooks/ping/handler.py"
! run3 && grep -q "secret-guard: hooks/ping/handler.py: API key" "$T/out" && ! grep -q 'sk-abc' "$T/out" && [[ "$(commits3)" == "$n" ]] \
  && [[ -z "$(git -C "$Y" diff --cached --name-only)" ]] && ok "917: secret guard refuses a token pattern, value not printed" || ko "917: guard pattern"
echo "key = 'not-a-real-key-0123456789'" > "$Y/hooks/ping/handler.py"
! run3 && grep -q "secret value from .env" "$T/out" && ! grep -q 'not-a-real' "$T/out" && ok "917: secret guard refuses a .env value" || ko "917: guard env value"
echo "t = 'fake-access-token-abcdefghijklmnop'" > "$Y/hooks/ping/handler.py"
! run3 && grep -q "secret value from .env or auth.json" "$T/out" && ok "917: secret guard refuses an auth.json value" || ko "917: guard auth value"
echo 'async def handle(e, c): return None' > "$Y/hooks/ping/handler.py"
run3 && remote3 hooks/ping/handler.py | grep -q 'return None' && ok "917: clean edit pushed after a refusal" || ko "917: resume after guard"
mkdir -p "$Y/plugins/fromgit"; git -C "$Y/plugins/fromgit" init -q; echo x > "$Y/plugins/fromgit/plugin.yaml"
git -C "$Y/plugins/fromgit" add -A; git -C "$Y/plugins/fromgit" -c user.name=t -c user.email=t@t commit -q -m x
echo '{"fromgit":{"source":"https://example.invalid/fromgit.git"}}' > "$Y/plugins/.install-metadata.json"
run3 && ! git --git-dir="$V/remote.git" ls-tree -r main | grep -q 'plugins/fromgit' && remote3 plugins/.install-metadata.json >/dev/null \
  && grep -q "embedded repository kept out of Git" "$T/out" && ok "917: git-installed plugin left out, install metadata versioned" || ko "917: embedded repo"
rm -rf "$Y/hooks/ping"
run3 && ! remote3 hooks/ping/HOOK.yaml >/dev/null && ok "917: removed hook deleted from Git" || ko "917: hook removal"
n="$(commits3)"; run3 && grep -q "up to date" "$T/out" && [[ "$(commits3)" == "$n" ]] && ok "917: second run is a no-op" || ko "917: idempotence"
git -C "$V/seed" pull -q; echo 'model: {default: y}' > "$V/seed/config.yaml"; git -C "$V/seed" add config.yaml; git -C "$V/seed" commit -qm remote-config; git -C "$V/seed" push -q
run3 && grep -q 'default: y' "$Y/config.yaml" && ok "917: config.yaml edited on Gitea is fast-forwarded" || ko "917: config ff"

echo "all hermes-config-sync tests passed"
