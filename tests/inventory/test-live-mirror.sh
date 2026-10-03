#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ENGINE="$ROOT/ops/mutagen/live-mirror"
CONTROLLER="$ENGINE/live-mirror.sh"
PROFILE_TOOL="$ENGINE/profile.py"
fail() { echo "live-mirror test failed: $*" >&2; exit 1; }

for file in \
  "$ENGINE/apply.sh" "$ENGINE/bootstrap.sh" "$ENGINE/launchd.sh" \
  "$CONTROLLER" "$ENGINE/lib.sh" "$PROFILE_TOOL" \
  "$ENGINE/profile.schema.json" "$ENGINE/runtime-versions.env" \
  "$ENGINE/common-ignores.txt" "$ENGINE/openssh/ssh" "$ENGINE/openssh/scp" \
  "$ENGINE/com.jeremiealcaraz.live-mirror.plist.template" \
  "$ENGINE/profiles/example.json" "$ENGINE/profiles/example.marker" \
  "$ENGINE/README.md" "$ROOT/docs/live-mirrors/MIGRATION.md"; do
  [[ -f "$file" ]] || fail "missing contract file: $file"
done

fake="$(mktemp -d)"
trap 'rm -rf "$fake"' EXIT
mkdir -p "$fake/home" "$fake/bin" "$fake/alpha-a" "$fake/alpha-b"
printf 'fixture marker\n' >"$fake/marker"
log="$fake/commands.log"

make_profile() {
  local id="$1" node="$2" source="$3" state="$4" logs="$5" destination="$6"
  jq -n \
    --arg id "$id" --arg node "$node" --arg source "$source" \
    --arg state "$state" --arg logs "$logs" --arg destination "$destination" \
    --arg marker "$fake/marker" '
    {
      api_version:"infra.jeremiealcaraz.com/live-mirror/v1",
      id:$id,
      source:$source,
      destination:{node:$node,host:("root@"+$node+"host.tailnet.example."),path:$destination},
      ownership:{owner:"mirror",group:"mirror"},
      marker:{name:".TEST_MUTAGEN_MIRROR",source:$marker},
      session:{name:$id,state_directory:$state},
      log_directory:$logs,
      launch_agent:{label:("com.jeremiealcaraz.live-mirror."+$id)},
      ignores:["/profile-generated"],
      compatibility:{strategy:"new",legacy_controller:null,legacy_state_directory:null,legacy_session_name:null,legacy_launch_agent_label:null}
    }' >"$fake/$id.json"
}
make_profile mirror-alpha alpha "$fake/alpha-a" "$fake/home/.local/state/live-mirror/alpha" "$fake/home/.local/log/live-mirror/alpha" /srv/alpha/repo
make_profile mirror-beta beta "$fake/alpha-b" "$fake/home/.local/state/live-mirror/beta" "$fake/home/.local/log/live-mirror/beta" /srv/beta/repo

cat >"$fake/bin/mutagen" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'mutagen[%s]' "${MUTAGEN_DATA_DIRECTORY:-bootstrap}" >>"$FAKE_LOG"
printf ' <%s>' "$@" >>"$FAKE_LOG"
printf '\n' >>"$FAKE_LOG"
if [[ "${1:-}" == version ]]; then echo 0.18.1; exit 0; fi
if [[ "${1:-}" == daemon && "${2:-}" == start ]]; then exit 0; fi
state="$MUTAGEN_DATA_DIRECTORY/session"
mkdir -p "$MUTAGEN_DATA_DIRECTORY"
if [[ "${1:-}" == sync && "${2:-}" == create ]]; then touch "$state"; exit 0; fi
if [[ "${1:-}" == sync && "${2:-}" == list ]]; then
  [[ -e "$state" ]] || exit 1
  if [[ " $* " == *" --long "* ]]; then
    cat <<DETAILS
Name: $FAKE_SESSION
Configuration:
    Synchronization mode: One Way Replica
    Ignores:
DETAILS
    while IFS= read -r pattern; do
      [[ -n "$pattern" && "$pattern" != \#* ]] && printf '        %s\n' "$pattern"
    done <"$FAKE_COMMON_IGNORES"
    printf '        /profile-generated\n'
    cat <<DETAILS
Alpha:
    URL: $FAKE_SOURCE
    Connected: Yes
Beta:
    URL: root@$FAKE_host.tailnet.example.:$FAKE_DESTINATION
    File mode: 0644
    Directory mode: 0755
    Default file/directory owner: mirror
    Default file/directory group: mirror
    Connected: Yes
Status: Watching for changes
DETAILS
  fi
  exit 0
fi
exit 0
EOF
chmod +x "$fake/bin/mutagen"

cat >"$fake/bin/ssh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'ssh[%s]' "${MUTAGEN_DATA_DIRECTORY:-unset}" >>"$FAKE_LOG"
printf ' <%s>' "$@" >>"$FAKE_LOG"
printf '\n' >>"$FAKE_LOG"
if [[ "${*: -1}" == *'cat >'* ]]; then
  cat >/dev/null || true
fi
exit 0
EOF
chmod +x "$fake/bin/ssh"

cat >"$fake/bin/tailscale" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "${1:-}" == status && "${2:-}" == --json ]]
jq -n --arg node "$FAKE_NODE" '{Peer:{test:{HostName:$node,DNSName:($node+"host.tailnet.example."),TailscaleIPs:["192.0.2.20"],sshHostKeys:["ssh-ed25519 AAAATEST"]}},Self:null}'
EOF
chmod +x "$fake/bin/tailscale"

cat >"$fake/bin/launchctl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'launchctl' >>"$FAKE_LOG"
printf ' <%s>' "$@" >>"$FAKE_LOG"
printf '\n' >>"$FAKE_LOG"
exit 0
EOF
cat >"$fake/bin/uname" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
  -s) printf 'Darwin\n' ;;
  -m) printf 'arm64\n' ;;
  *) printf 'Darwin\n' ;;
esac
EOF
cat >"$fake/bin/plutil" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "${1:-}" == -lint ]]
EOF
chmod +x "$fake/bin/launchctl" "$fake/bin/uname" "$fake/bin/plutil"

export HOME="$fake/home"
export LIVE_MIRROR_MUTAGEN_BIN="$fake/bin/mutagen"
export LIVE_MIRROR_SSH_BIN="$fake/bin/ssh"
export LIVE_MIRROR_TAILSCALE_BIN="$fake/bin/tailscale"
export FAKE_LOG="$log"
export FAKE_COMMON_IGNORES="$ENGINE/common-ignores.txt"

run_profile() {
  local profile="$1" node="$2" source="$3" destination="$4" action="$5"
  export FAKE_NODE="$node" FAKE_SOURCE="$source" FAKE_DESTINATION="$destination" FAKE_SESSION
  FAKE_SESSION="$(jq -r '.session.name' "$profile")"
  "$CONTROLLER" "$profile" "$action" >/dev/null
}

"$PROFILE_TOOL" validate "$fake/mirror-alpha.json" --repo-root "$ROOT" >/dev/null
"$PROFILE_TOOL" validate "$fake/mirror-beta.json" --repo-root "$ROOT" >/dev/null

run_profile "$fake/mirror-alpha.json" alpha "$fake/alpha-a" /srv/alpha/repo start &
pid_a=$!
run_profile "$fake/mirror-beta.json" beta "$fake/alpha-b" /srv/beta/repo start &
pid_b=$!
wait "$pid_a" "$pid_b"

for tuple in \
  "$fake/mirror-alpha.json|alpha|$fake/alpha-a|/srv/alpha/repo" \
  "$fake/mirror-beta.json|beta|$fake/alpha-b|/srv/beta/repo"; do
  IFS='|' read -r profile node source destination <<<"$tuple"
  for action in ensure status monitor flush pause resume smoke check stop; do
    run_profile "$profile" "$node" "$source" "$destination" "$action"
  done
done

state_a="$fake/home/.local/state/live-mirror/alpha"
state_b="$fake/home/.local/state/live-mirror/beta"
[[ -e "$state_a/mutagen/session" && -e "$state_b/mutagen/session" ]] || fail "isolated session state missing"
[[ "$state_a" != "$state_b" ]] || fail "profiles share state"
for known_hosts in "$state_a/ssh_known_hosts" "$state_b/ssh_known_hosts"; do
  [[ "$(python3 -c 'import os, stat, sys; print(oct(stat.S_IMODE(os.stat(sys.argv[1]).st_mode))[2:])' "$known_hosts")" == 600 ]] || fail "known_hosts mode is not 0600: $known_hosts"
done
grep -Fq 'host.tailnet.example. ssh-ed25519 AAAATEST' "$state_a/ssh_known_hosts" || fail "alpha host key missing"
grep -Fq 'host.tailnet.example. ssh-ed25519 AAAATEST' "$state_b/ssh_known_hosts" || fail "beta host key missing"

# A vanished Pi session can leave a placeholder directory behind. It must never
# become the alpha of a one-way mirror and overwrite the remote code workspace.
touch "$fake/alpha-a/.pi-cwd-placeholder"
if run_profile "$fake/mirror-alpha.json" alpha "$fake/alpha-a" /srv/alpha/repo ensure 2>/dev/null; then
  fail "Pi placeholder directory accepted as a mirror alpha"
fi
rm -f "$fake/alpha-a/.pi-cwd-placeholder"

for action in '<sync> <create>' '<sync> <list>' '<sync> <monitor>' '<sync> <flush>' '<sync> <pause>' '<sync> <resume>'; do
  grep -Fq "$action" "$log" || fail "fake Mutagen coverage missing: $action"
done
grep -Fq "install -m 0444 -o root -g 'mirror'" "$log" || fail "remote marker is not root-owned"

for expected in \
  '<--mode> <one-way-replica>' '<--ignore-vcs>' '<--no-global-configuration>' \
  '<--ignore> <.git>' '<--ignore> <.env>' '<--ignore> <node_modules>' \
  '<--ignore> <pb_data>' '<--ignore> <*.sqlite>' '<--ignore> </profile-generated>'; do
  grep -Fq -- "$expected" "$log" || fail "Mutagen argument missing: $expected"
done

# The audited Go source directory is the only allowed narrow exception.
content_profile="$ROOT/hosts/marigold/services/content-sync/mimicontent-live-mirror.json"
"$PROFILE_TOOL" validate "$content_profile" --repo-root "$ROOT" >/dev/null
"$PROFILE_TOOL" ignores "$content_profile" --repo-root "$ROOT" --common-ignores "$ENGINE/common-ignores.txt" >"$fake/content-ignores.txt"
grep -Fxq '!/apps/kiwifs/internal/storage' "$fake/content-ignores.txt" || fail "Go source exception missing"
for unsafe in '!storage' '!/apps/kiwifs/internal/storage/**' '!/apps/kiwifs/internal/storage/.env'; do
  jq --arg pattern "$unsafe" '.ignores=[$pattern]' "$content_profile" >"$fake/unsafe-exception.json"
  if "$PROFILE_TOOL" validate "$fake/unsafe-exception.json" --repo-root "$ROOT" >/dev/null 2>&1; then
    fail "broad or secret exception accepted: $unsafe"
  fi
done

# Profiles may add ignores, but cannot negate mandatory common exclusions.
jq '.ignores=["!secrets"]' "$fake/mirror-alpha.json" >"$fake/negative-ignore.json"
if "$PROFILE_TOOL" validate "$fake/negative-ignore.json" --repo-root "$ROOT" >/dev/null 2>&1; then
  fail "negative ignore weakened the common policy"
fi
for mutation in source-root remote-root parent-state unsafe-host; do
  case "$mutation" in
    source-root) filter='.source="/"' ;;
    remote-root) filter='.destination.path="/"' ;;
    parent-state) filter='.session.state_directory="~/.local/state/../escape"' ;;
    unsafe-host) filter='.destination.host="root@example;touch /tmp/bad"' ;;
  esac
  jq "$filter" "$fake/mirror-alpha.json" >"$fake/invalid-$mutation.json"
  if "$PROFILE_TOOL" validate "$fake/invalid-$mutation.json" --repo-root "$ROOT" >/dev/null 2>&1; then
    fail "dangerous profile accepted: $mutation"
  fi
done

# A reuse profile must preserve state, session and LaunchAgent identities exactly.
jq '.compatibility={strategy:"reuse",legacy_controller:"ops/legacy/controller.sh",legacy_state_directory:.session.state_directory,legacy_session_name:.session.name,legacy_launch_agent_label:.launch_agent.label}' \
  "$fake/mirror-alpha.json" >"$fake/reuse.json"
"$PROFILE_TOOL" validate "$fake/reuse.json" --repo-root "$ROOT" >/dev/null
jq '.session.name="changed-session"' "$fake/reuse.json" >"$fake/reuse-drift.json"
if "$PROFILE_TOOL" validate "$fake/reuse-drift.json" --repo-root "$ROOT" >/dev/null 2>&1; then
  fail "reuse profile accepted session identity drift"
fi
jq '.compatibility.strategy="replace" | .session.state_directory="~/.local/state/live-mirror/replacement"' \
  "$fake/reuse.json" >"$fake/replace.json"
"$PROFILE_TOOL" validate "$fake/replace.json" --repo-root "$ROOT" >/dev/null
jq '.session.state_directory=.compatibility.legacy_state_directory' "$fake/replace.json" >"$fake/replace-shared-state.json"
if "$PROFILE_TOOL" validate "$fake/replace-shared-state.json" --repo-root "$ROOT" >/dev/null 2>&1; then
  fail "replace profile accepted the legacy state directory"
fi

# Apply is covered end-to-end with fake Mutagen/SSH/Tailscale/launchctl and temp paths.
fake_install="$fake/install"
mkdir -p "$fake_install/bin"
cp "$fake/bin/mutagen" "$fake_install/bin/mutagen"
printf 'fake agents\n' >"$fake_install/bin/mutagen-agents.tar.gz"
export LIVE_MIRROR_INSTALL_ROOT="$fake_install"
export PATH="$fake/bin:$PATH"
export FAKE_NODE=alpha FAKE_SOURCE="$fake/alpha-a" FAKE_DESTINATION=/srv/alpha/repo FAKE_SESSION=mirror-alpha
"$ENGINE/apply.sh" "$fake/mirror-alpha.json" apply >/dev/null
[[ -f "$fake/home/Library/LaunchAgents/com.jeremiealcaraz.live-mirror.mirror-alpha.plist" ]] || fail "fake apply did not install its temp LaunchAgent"
grep -Fq '<bootstrap>' "$log" || fail "fake launchctl bootstrap coverage missing"
"$ENGINE/launchd.sh" "$fake/mirror-alpha.json" remove >/dev/null
[[ ! -e "$fake/home/Library/LaunchAgents/com.jeremiealcaraz.live-mirror.mirror-alpha.plist" ]] || fail "fake LaunchAgent remove failed"
unset LIVE_MIRROR_INSTALL_ROOT

# Dry-runs validate locally but do not create runtime state, binaries or plists.
dry_home="$fake/dry-home"
mkdir -p "$dry_home"
HOME="$dry_home" "$ENGINE/apply.sh" "$ENGINE/profiles/example.json" dry-run >/dev/null
[[ ! -e "$dry_home/.local/libexec/live-mirror" ]] || fail "dry-run installed Mutagen"
[[ ! -e "$dry_home/Library/LaunchAgents" ]] || fail "dry-run installed a LaunchAgent"
"$ENGINE/launchd.sh" "$fake/mirror-alpha.json" dry-run >/dev/null
plutil -lint "$ENGINE/com.jeremiealcaraz.live-mirror.plist.template" >/dev/null

for wrapper in "$ENGINE/openssh/ssh" "$ENGINE/openssh/scp"; do
  grep -Fq 'StrictHostKeyChecking=yes' "$wrapper" || fail "strict host checking missing: $wrapper"
  grep -Fq 'UpdateHostKeys=no' "$wrapper" || fail "host key mutation enabled: $wrapper"
  if rg -n 'StrictHostKeyChecking=no|ssh-keyscan' "$wrapper" >/dev/null; then fail "unsafe SSH trust: $wrapper"; fi
done
if rg -n '^[[:space:]]*(reset|terminate)\)' "$CONTROLLER" >/dev/null; then
  fail "destructive normal command is exposed"
fi
if rg -n 'j12z|bluebell|mimibook|buttercup|oss-observatory|cosmos|acacia' \
  "$ENGINE" --glob '!README.md' --glob '!common-ignores.txt' --glob '!example.*' >/dev/null; then
  fail "shared engine references a specific application"
fi

grep -Fxq 'MUTAGEN_VERSION=0.18.1' "$ENGINE/runtime-versions.env" || fail "Mutagen version is not pinned"
grep -Fxq 'MUTAGEN_DARWIN_ARM64_SHA256=6f810416d9e5fc4fd5e18431146f8b3c5a2056ba5a24f76c1e66da86eb3257e2' "$ENGINE/runtime-versions.env" || fail "Mutagen checksum drift"
for script in "$ENGINE"/*.sh "$ENGINE"/openssh/*; do bash -n "$script"; done
shellcheck "$ENGINE"/*.sh "$ENGINE"/openssh/*
python3 -m py_compile "$PROFILE_TOOL"

for recipe in live-mirror live-mirror-apply live-mirror-launchd live-mirror-validate live-mirror-test; do
  rg -q "^${recipe} " "$ROOT/justfile" || rg -q "^${recipe}:" "$ROOT/justfile" || fail "missing just recipe: $recipe"
done
printf 'live-mirror tests: schema, dangerous paths, pinned runtime, fake transports/actions, strict SSH, isolation, dry-run and LaunchAgent passed\n'
